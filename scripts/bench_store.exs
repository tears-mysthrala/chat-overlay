alias ChatOverlay.{Event, Store}

for n <- 1..5 do
  {:ok, s} = Store.start_link(sources: [%{"platform" => "twitch", "channel" => "one"}])

  for i <- 1..500 do
    id = Integer.to_string(i)

    :ok =
      Store.ingest(
        s,
        Event.new("twitch", "one", "message", id, %{
          "message_id" => id,
          "author_id" => "a",
          "author_display" => "Example",
          "text" => String.duplicate("x", 512)
        })
      )
  end

  %{cursor: latest} = Store.read(s)
  [epoch, seq] = String.split(latest, ":")
  prev = "#{epoch}:#{String.to_integer(seq) - 2}"
  512 = length(:sys.get_state(s).ring)

  for {kind, cursor, count} <- [{"current", latest, 0}, {"delta", prev, 2}] do
    :erlang.garbage_collect(s)
    {:reductions, before_r} = Process.info(s, :reductions)

    {micros, :ok} =
      :timer.tc(fn ->
        Enum.each(1..10_000, fn _ ->
          %{cursor: ^latest, events: events} = Store.read(s, cursor)
          ^count = length(events)
        end)
      end)

    {:reductions, after_r} = Process.info(s, :reductions)
    IO.puts("#{kind},#{n},#{micros},#{after_r - before_r}")
  end

  GenServer.stop(s)
end
