alias ChatOverlay.{Event, Store}

# Report Store process work separately from caller wall time. Seed through
# the public API so the same benchmark also works before the expiry change.
IO.puts("barriers,round,reads,elapsed_us,store_reductions")

for count <- [0, 1, 32, 256, 1024, 4096], round <- 1..5 do
  {:ok, store} = Store.start_link(sources: [%{"platform" => "twitch", "channel" => "one"}])

  for i <- 1..count//1 do
    event = Event.new("twitch", "one", "delete_message", "del-#{i}", %{"message_id" => "#{i}"})
    :ok = Store.ingest(store, event)
  end

  message =
    Event.new("twitch", "one", "message", "live", %{
      "message_id" => "live",
      "author_id" => "a",
      "author_display" => "Example",
      "text" => "Live"
    })

  :ok = Store.ingest(store, message)

  %{cursor: cursor, events: [_, %{"payload" => %{"messages" => [%{"upstream_id" => "live"}]}}]} =
    Store.read(store)

  ^count = map_size(:sys.get_state(store).barriers)
  read = fn _ -> %{cursor: ^cursor, events: []} = Store.read(store, cursor) end
  Enum.each(1..20, read)
  :erlang.garbage_collect(store)
  {:reductions, before_r} = Process.info(store, :reductions)
  {us, :ok} = :timer.tc(fn -> Enum.each(1..2000, read) end)
  {:reductions, after_r} = Process.info(store, :reductions)
  ^count = map_size(:sys.get_state(store).barriers)
  GenServer.stop(store)
  IO.puts("#{count},#{round},2000,#{us},#{after_r - before_r}")
end
