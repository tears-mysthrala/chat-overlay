defmodule ChatOverlay.StoreTest do
  use ExUnit.Case, async: true
  alias ChatOverlay.{Event, Store}

  setup do
    store =
      start_supervised!(%{
        id: Store,
        start:
          {Store, :start_link,
           [
             [
               sources: [
                 %{"platform" => "twitch", "channel" => "one"},
                 %{"platform" => "youtube", "channel" => "two"}
               ]
             ]
           ]}
      })

    %{store: store}
  end

  defp message(id, opts \\ []) do
    Event.new(
      opts[:platform] || "twitch",
      opts[:channel] || "one",
      "message",
      opts[:event_id] || "event-#{id}",
      %{
        "message_id" => to_string(id),
        "author_id" => opts[:author] || "author",
        "author_display" => "Nombre repetido",
        "text" => opts[:text] || "Hola"
      },
      occurred_at: opts[:at] || "2026-09-20T10:00:00Z"
    )
  end

  defp visible(store) do
    %{events: [_, %{"event" => "snapshot", "payload" => p}]} = Store.read(store)
    p["messages"]
  end

  test "dedup uses event type and source; profiles reject foreign sources", %{store: s} do
    assert :ok = Store.ingest(s, message(1))
    assert :duplicate = Store.ingest(s, message(1))
    assert :ok = Store.ingest(s, message(1, platform: "youtube", channel: "two"))
    assert {:error, :invalid_event} = Store.ingest(s, message(2, channel: "private"))
    assert length(visible(s)) == 2
    deletion = Event.new("twitch", "one", "delete_message", "event-1", %{"message_id" => "1"})
    assert :ok = Store.ingest(s, deletion)
    assert [%{"platform" => "youtube"}] = visible(s)

    assert {:error, :deleted} =
             Store.ingest(s, message(1, event_id: "new-id", at: "2026-09-21T10:00:00Z"))
  end

  test "author deletion ignores display names and suppresses delayed history", %{store: s} do
    Store.ingest(s, message(1, author: "a"))
    Store.ingest(s, message(2, author: "b"))

    Store.ingest(
      s,
      Event.new("twitch", "one", "delete_author", "delete", %{"author_id" => "a"},
        occurred_at: "2026-09-20T11:00:00Z"
      )
    )

    assert [%{"payload" => %{"author_id" => "b"}}] = visible(s)
    assert {:error, :deleted} = Store.ingest(s, message(3, author: "a"))
    assert :ok = Store.ingest(s, message(4, author: "a", at: "2026-09-20T12:00:00Z"))
  end

  test "clear and replay cannot restore deleted messages", %{store: s} do
    Store.ingest(s, message(1))
    cursor = Store.read(s).cursor
    Store.ingest(s, Event.new("twitch", "one", "clear_channel", "clear", %{"scope" => "channel"}))
    assert [%{"event" => "reset"}, %{"event" => "snapshot"}] = Store.read(s, cursor).events
    assert [] = visible(s)
    assert {:error, :deleted} = Store.ingest(s, message(2))

    assert [%{"event" => "reset"}, %{"event" => "snapshot", "payload" => %{"messages" => []}}] =
             Store.read(s, "old:1").events
  end

  test "history, dedup and replay are bounded; slow viewer gets reset", %{store: s} do
    cursor = Store.read(s).cursor
    for n <- 1..4200, do: assert(:ok == Store.ingest(s, message(n)))
    assert length(visible(s)) == 100
    assert [%{"event" => "reset"}, _] = Store.read(s, cursor).events
    state = :sys.get_state(s)
    assert length(state.ring) == 512
    assert map_size(state.seen) == 4096
    assert :queue.len(state.seen_order) == 4096
    assert Store.read(s, Store.read(s).cursor).events == []
  end

  test "replay starts exactly at the retained boundary and returns the ordered suffix", %{
    store: s
  } do
    for n <- 1..400, do: assert(:ok == Store.ingest(s, message(n)))
    %{epoch: epoch, sequence: last} = :sys.get_state(s)
    first = last - 511
    events = Store.read(s, "#{epoch}:#{first - 1}").events
    assert Enum.map(events, & &1["local_sequence"]) == Enum.to_list(first..last)
    assert Store.read(s, "#{epoch}:#{last - 2}").events == Enum.take(events, -2)

    for seq <- [first - 2, last + 1] do
      assert [%{"event" => "reset"}, %{"event" => "snapshot"}] =
               Store.read(s, "#{epoch}:#{seq}").events
    end
  end

  test "expiry drops only the oldest prefix and preserves a refreshed message", %{store: s} do
    for n <- 1..3, do: assert(:ok == Store.ingest(s, message(n)))
    assert :ok = Store.ingest(s, message(1, event_id: "fresh", text: "new"))
    cursor = Store.read(s).cursor
    past = System.monotonic_time(:millisecond) - 1

    :sys.replace_state(s, fn state ->
      [oldest | rest] = state.messages
      %{state | messages: [%{oldest | expires: past} | rest]}
    end)

    assert [%{"event" => "reset"}, %{"payload" => %{"messages" => messages}}] =
             Store.read(s, cursor).events

    assert Enum.map(messages, & &1["upstream_id"]) == ["event-3", "fresh"]
    assert :sys.get_state(s).ring == []
  end

  test "expired replay head resets the cursor while a newer message stays live", %{store: s} do
    assert :ok = Store.ingest(s, message(1))
    deletion = Event.new("twitch", "one", "delete_message", "delete", %{"message_id" => "1"})
    assert :ok = Store.ingest(s, deletion)
    assert :ok = Store.ingest(s, message(2))
    cursor = Store.read(s).cursor
    past = System.monotonic_time(:millisecond) - 1

    :sys.replace_state(s, fn state ->
      [%{event: %{"event" => "delete_message"}} = oldest | rest] = state.ring
      %{state | ring: [%{oldest | expires: past} | rest]}
    end)

    result = Store.read(s, cursor)

    assert [
             %{"event" => "reset"},
             %{
               "event" => "snapshot",
               "payload" => %{"messages" => [%{"upstream_id" => "event-2"}]}
             }
           ] = result.events

    assert :sys.get_state(s).ring == []
    assert Store.read(s, result.cursor).events == []
  end

  test "expiry replaces visible state and replay ends in that snapshot", %{store: s} do
    Store.ingest(s, message(1))
    cursor = Store.read(s).cursor

    :sys.replace_state(s, fn state ->
      %{
        state
        | messages:
            Enum.map(
              state.messages,
              &Map.put(&1, :expires, System.monotonic_time(:millisecond) - 1)
            )
      }
    end)

    assert [%{"event" => "reset"}, %{"event" => "snapshot", "payload" => %{"messages" => []}}] =
             Store.read(s, cursor).events

    assert [] == visible(s)
  end

  test "replacement cannot create an absent message", %{store: s} do
    replacement =
      Event.new("twitch", "one", "replace", "r1", %{
        "message_id" => "1",
        "message" => message(1)["payload"]
      })

    assert {:error, :missing_message} = Store.ingest(s, replacement)
    Store.ingest(s, message(1))
    assert :ok = Store.ingest(s, put_in(replacement, ["payload", "message", "text"], "Edited"))
    assert [%{"payload" => %{"text" => "Edited"}}] = visible(s)
  end

  test "a due sweep drops only expired barriers and schedules the next live one", %{store: s} do
    for id <- ["1", "2"] do
      deletion = Event.new("twitch", "one", "delete_message", "del-#{id}", %{"message_id" => id})
      assert :ok = Store.ingest(s, deletion)
    end

    cursor = Store.read(s).cursor
    state = :sys.get_state(s)
    key1 = {:message, {{"twitch", "one"}, nil, "1"}}
    key2 = {:message, {{"twitch", "one"}, nil, "2"}}
    assert {first, _} = Map.fetch!(state.barriers, key1)
    assert state.next_barrier_expiry == first
    {second, _} = Map.fetch!(state.barriers, key2)

    expire_barrier(s, key1)
    assert Store.read(s, cursor).events == []
    assert :sys.get_state(s).next_barrier_expiry == second
    assert :ok = Store.ingest(s, message(1))
    assert {:error, :deleted} = Store.ingest(s, message(2))

    expire_barrier(s, key2)
    send(s, :expire)
    assert %{barriers: barriers, next_barrier_expiry: nil} = :sys.get_state(s)
    assert barriers == %{}
    assert :ok = Store.ingest(s, message(2))
  end

  test "an early sweep after refreshing a deletion keeps the new expiry and cutoff", %{store: s} do
    delete = fn id, at ->
      Event.new("twitch", "one", "delete_author", id, %{"author_id" => "author"}, occurred_at: at)
    end

    assert :ok = Store.ingest(s, delete.("new", "2026-09-20T12:00:00Z"))
    key = {:author, {"twitch", "one"}, "author"}
    # Model a refresh just before the old deadline, without racing the periodic timer.
    :sys.replace_state(s, fn state ->
      expires = System.monotonic_time(:millisecond) + 60_000
      put_barrier_deadline(state, key, expires)
    end)

    assert :ok = Store.ingest(s, delete.("late", "2026-09-20T11:00:00Z"))
    state = :sys.get_state(s)
    {renewed, "2026-09-20T12:00:00Z"} = Map.fetch!(state.barriers, key)
    assert renewed > state.next_barrier_expiry

    :sys.replace_state(s, &%{&1 | next_barrier_expiry: System.monotonic_time(:millisecond)})
    Store.read(s)
    assert :sys.get_state(s).next_barrier_expiry == renewed
    assert {:error, :deleted} = Store.ingest(s, message(1, at: "2026-09-20T11:30:00Z"))
  end

  defp expire_barrier(s, key) do
    :sys.replace_state(s, &put_barrier_deadline(&1, key, System.monotonic_time(:millisecond)))
  end

  defp put_barrier_deadline(state, key, expires) do
    barriers = Map.update!(state.barriers, key, fn {_, at} -> {expires, at} end)
    %{state | barriers: barriers, next_barrier_expiry: expires}
  end

  test "deletion barriers never move backwards and floods reset all sources within bounds", %{
    store: s
  } do
    for {id, at} <- [{"new", "2026-09-20T12:00:00Z"}, {"late", "2026-09-20T11:00:00Z"}] do
      assert :ok =
               Store.ingest(
                 s,
                 Event.new("twitch", "one", "delete_author", id, %{"author_id" => "author"},
                   occurred_at: at
                 )
               )
    end

    assert {:error, :deleted} = Store.ingest(s, message(1, at: "2026-09-20T11:30:00Z"))

    for n <- 1..4095 do
      assert :ok =
               Store.ingest(
                 s,
                 Event.new("twitch", "one", "delete_message", "delete-#{n}", %{
                   "message_id" => "#{n}"
                 })
               )
    end

    cursor = Store.read(s).cursor

    assert :ok =
             Store.ingest(
               s,
               Event.new("youtube", "two", "delete_message", "overflow", %{
                 "message_id" => "other"
               })
             )

    state = :sys.get_state(s)
    assert map_size(state.barriers) == 2

    assert Enum.all?(state.barriers, fn {{:channel, _}, {expires, _}} ->
             expires == state.next_barrier_expiry
           end)

    assert [%{"event" => "reset"}, _] = Store.read(s, cursor).events
    assert {:error, :deleted} = Store.ingest(s, message(5000))
  end

  test "deleted text is purged from replay even with no visible history", %{store: s} do
    before = Store.read(s).cursor
    assert :ok = Store.ingest(s, message(1, text: "deleted-private-text"))

    assert :ok =
             Store.ingest(
               s,
               Event.new("twitch", "one", "delete_message", "delete", %{"message_id" => "1"})
             )

    refute ChatOverlay.JSON.encode(Store.read(s, before).events) =~ "deleted-private-text"
    refute inspect(:sys.get_state(s).ring) =~ "deleted-private-text"

    :sys.replace_state(s, fn state ->
      %{
        state
        | ring:
            Enum.map(state.ring, &Map.put(&1, :expires, System.monotonic_time(:millisecond) - 1))
      }
    end)

    old = Store.read(s).cursor
    assert :sys.get_state(s).ring == []
    assert Store.read(s, old).events == []
  end

  test "capacity evictions reach a platform-filtered viewer", %{store: s} do
    assert :ok = Store.ingest(s, message(1))
    cursor = Store.read(s).cursor

    for n <- 1..100,
        do: assert(:ok == Store.ingest(s, message(n, platform: "youtube", channel: "two")))

    events = Store.read(s, cursor).events |> ChatOverlay.Stream.filter_events(["twitch"])
    assert [%{"event" => "delete_message", "payload" => %{"message_id" => "1"}}] = events
    refute Map.has_key?(hd(events), "local_sequence")
    assert Enum.all?(visible(s), &(&1["platform"] == "youtube"))
  end

  test "delayed bulk deletion preserves messages newer than its effective cutoff", %{store: s} do
    assert :ok = Store.ingest(s, message(1, at: "2026-09-20T11:59:00Z"))
    assert :ok = Store.ingest(s, message(2, at: "2026-09-20T12:01:00Z"))

    for {type, payload} <- [
          {"delete_author", %{"author_id" => "author"}},
          {"clear_channel", %{"scope" => "channel"}}
        ] do
      assert :ok =
               Store.ingest(
                 s,
                 Event.new("twitch", "one", type, type, payload,
                   occurred_at: "2026-09-20T12:00:00Z"
                 )
               )

      assert [%{"payload" => %{"message_id" => "2"}}] = visible(s)
    end
  end

  test "throttles redundant source_state events within 30s", %{store: s} do
    make_state = fn state, at ->
      Event.new(
        "twitch",
        "one",
        "source_state",
        Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false),
        %{"state" => state, "observed_at" => at}
      )
    end

    e1 = make_state.("available", "2026-09-20T12:00:00Z")
    assert :ok = Store.ingest(s, e1)

    # Identical state within 30s is a no-op
    e2 = make_state.("available", "2026-09-20T12:00:10Z")
    assert :ok = Store.ingest(s, e2)

    # Different state is accepted
    e3 = make_state.("degraded", "2026-09-20T12:00:15Z")
    assert :ok = Store.ingest(s, e3)

    # Identical state after 30s is accepted
    e4 = make_state.("degraded", "2026-09-20T12:01:00Z")
    assert :ok = Store.ingest(s, e4)
  end
end
