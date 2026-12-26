defmodule ChatOverlay.Store do
  @moduledoc "Single-owner overlay state. Bounded replay, dedup and deletion barriers; no disk."
  use GenServer
  alias ChatOverlay.Event
  @history_ms 1_800_000
  @ring 512
  @seen 4096
  @barriers 4096
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: opts[:name])
  def name(handle), do: {:via, Registry, {ChatOverlay.Registry, {:store, handle}}}

  def child_spec(profile),
    do: %{
      id: {:store, profile["handle"]},
      start:
        {__MODULE__, :start_link, [[name: name(profile["handle"]), sources: profile["sources"]]]}
    }

  def ingest(server, event), do: GenServer.call(server, {:ingest, event})
  def read(server, cursor \\ nil), do: GenServer.call(server, {:read, cursor})
  def update_sources(server, sources), do: GenServer.call(server, {:update_sources, sources})
  def preview(server, payload), do: GenServer.call(server, {:preview, payload})
  def preview_since(server, sequence), do: GenServer.call(server, {:preview_since, sequence})

  def init(opts) do
    Process.send_after(self(), :expire, 1000)

    {:ok,
     %{
       epoch: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false),
       sequence: 0,
       preview_sequence: 0,
       preview: nil,
       preview_at: nil,
       messages: [],
       states: %{},
       ring: [],
       seen: %{},
       seen_order: :queue.new(),
       barriers: %{},
       next_barrier_expiry: nil,
       sources: MapSet.new(Enum.map(opts[:sources] || [], &{&1["platform"], &1["channel"]}))
     }}
  end

  def format_status(status), do: Map.put(status, :state, :redacted_overlay_state)

  def handle_call({:preview, payload}, _, s) do
    now = System.monotonic_time(:millisecond)

    if s.preview_at != nil and now - s.preview_at < 10_000 do
      {:reply, {:error, :cooldown}, s}
    else
      sequence = s.preview_sequence + 1

      event =
        Map.merge(payload, %{
          "id" => Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false),
          "expires_at" => System.system_time(:millisecond) + 10_000
        })

      {:reply, :ok, %{s | preview_sequence: sequence, preview: event, preview_at: now}}
    end
  end

  def handle_call({:preview_since, sequence}, _, s) do
    event =
      if is_integer(sequence) and sequence < s.preview_sequence and s.preview != nil and
           s.preview["expires_at"] > System.system_time(:millisecond), do: s.preview, else: nil

    {:reply, {s.preview_sequence, event}, s}
  end

  def handle_call({:ingest, e}, _, s) do
    if Event.valid?(e) and MapSet.member?(s.sources, source(e)) do
      key = {source(e), e["emission_session"], e["event"], e["upstream_id"]}

      if Map.has_key?(s.seen, key) do
        {:reply, :duplicate, s}
      else
        case apply_event(s, e) do
          {:ok, next} -> {:reply, :ok, next |> remember(key) |> append(e)}
          {:noop, next} -> {:reply, :ok, next}
          {:error, reason} -> {:reply, {:error, reason}, s}
        end
      end
    else
      {:reply, {:error, :invalid_event}, s}
    end
  end

  def handle_call({:update_sources, new_sources}, _, s) do
    allowed = MapSet.new(Enum.map(new_sources || [], &{&1["platform"], &1["channel"]}))
    {:reply, :ok, %{s | sources: allowed}}
  end

  def handle_call({:read, cursor}, _, s) do
    s = expire(s)
    latest = cursor(s)

    reply =
      cond do
        cursor == latest ->
          %{cursor: latest, events: []}

        events = replay(s, cursor) ->
          %{cursor: latest, events: events}

        true ->
          %{cursor: latest, events: [reset(s), snapshot(s)]}
      end

    {:reply, reply, s}
  end

  def handle_info(:expire, s) do
    Process.send_after(self(), :expire, 1000)
    {:noreply, expire(s)}
  end

  defp apply_event(s, %{"event" => type} = e) when type in ["message", "replace"] do
    p = if type == "replace", do: e["payload"]["message"], else: e["payload"]
    key = {source(e), e["emission_session"], p["message_id"]}

    blocked =
      Enum.any?(
        [{:message, key}, {:author, source(e), p["author_id"]}, {:channel, source(e)}],
        fn barrier ->
          case Map.get(s.barriers, barrier) do
            nil ->
              false

            {_expires, occurred_at} ->
              match?({:message, _}, barrier) or type == "replace" or
                older?(e["occurred_at"], occurred_at)
          end
        end
      )

    cond do
      blocked ->
        {:error, :deleted}

      type == "replace" and not Enum.any?(s.messages, &(&1.key == key)) ->
        {:error, :missing_message}

      true ->
        message = %{
          key: key,
          source: source(e),
          expires: now() + @history_ms,
          event: Map.put(e, "payload", p) |> Map.put("event", "message")
        }

        next_messages = Enum.reject(s.messages, &(&1.key == key)) ++ [message]
        {evicted, kept} = Enum.split(next_messages, max(0, length(next_messages) - 100))
        # View filters must also receive capacity eviction for their own platform.
        s =
          Enum.reduce(evicted, s, fn old, acc ->
            event =
              Event.new(
                old.event["platform"],
                old.event["channel"],
                "delete_message",
                "evicted-#{System.unique_integer([:positive])}",
                %{"message_id" => old.event["payload"]["message_id"]},
                session: old.event["emission_session"]
              )

            append(acc, event)
          end)

        {:ok, %{s | messages: kept}}
    end
  end

  defp apply_event(s, %{"event" => "source_state"} = e) do
    src = source(e)
    stored = Map.get(s.states, src)

    if stored &&
         stored["payload"]["state"] == e["payload"]["state"] &&
         recent_state?(stored["payload"]["observed_at"], e["payload"]["observed_at"], 30) do
      {:noop, s}
    else
      {:ok, %{s | states: Map.put(s.states, src, e)}}
    end
  end

  defp apply_event(s, e) do
    p = e["payload"]

    {key, reject} =
      case e["event"] do
        "delete_message" ->
          key = {source(e), e["emission_session"], p["message_id"]}
          {{:message, key}, fn m -> m.key == key end}

        "delete_author" ->
          {{:author, source(e), p["author_id"]},
           fn m -> m.source == source(e) and m.event["payload"]["author_id"] == p["author_id"] end}

        "clear_channel" ->
          {{:channel, source(e)}, fn m -> m.source == source(e) end}
      end

    if map_size(s.barriers) < @barriers or Map.has_key?(s.barriers, key) do
      # Missing source times fail closed for history received after a deletion.
      at = e["occurred_at"] || e["received_at"]

      at =
        case Map.get(s.barriers, key) do
          {_, previous} -> if older?(at, previous), do: previous, else: at
          nil -> at
        end

      expires = now() + @history_ms

      {:ok,
       %{
         s
         | messages:
             Enum.reject(s.messages, fn m ->
               reject.(m) and
                 (e["event"] == "delete_message" or older?(m.event["occurred_at"], at))
             end),
           barriers: Map.put(s.barriers, key, {expires, at}),
           # One monotonic TTL. Refreshing the oldest key can only make this
           # deadline early, in which case the next sweep will correct it.
           next_barrier_expiry: s.next_barrier_expiry || expires,
           ring: [],
           sequence: s.sequence + 1
       }}
    else
      # Fail closed under deletion floods: compact into one channel barrier,
      # clear that source and change epoch so every viewer receives the new state.
      expires = now() + @history_ms

      barriers =
        Map.new(s.sources, fn src ->
          {{:channel, src}, {expires, e["received_at"]}}
        end)

      states =
        Map.new(s.sources, fn {platform, channel} = src ->
          {src, Event.source_state(platform, channel, "degraded")}
        end)

      {:ok,
       %{
         s
         | messages: [],
           barriers: barriers,
           next_barrier_expiry: expires,
           epoch: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false),
           sequence: 0,
           ring: [],
           states: states
       }}
    end
  end

  defp older?(nil, _), do: true

  defp older?(at, barrier) do
    {:ok, a, _} = DateTime.from_iso8601(at)
    {:ok, b, _} = DateTime.from_iso8601(barrier)
    DateTime.compare(a, b) != :gt
  end

  defp recent_state?(stored_at, incoming_at, max_seconds)
       when is_binary(stored_at) and is_binary(incoming_at) do
    with {:ok, a, _} <- DateTime.from_iso8601(stored_at),
         {:ok, b, _} <- DateTime.from_iso8601(incoming_at) do
      abs(DateTime.diff(b, a, :second)) < max_seconds
    else
      _ -> false
    end
  end

  defp recent_state?(_, _, _), do: false

  defp remember(s, key) do
    seen = Map.put(s.seen, key, true)
    queue = :queue.in(key, s.seen_order)

    if map_size(seen) > @seen do
      {{:value, old}, queue} = :queue.out(queue)
      %{s | seen: Map.delete(seen, old), seen_order: queue}
    else
      %{s | seen: seen, seen_order: queue}
    end
  end

  defp append(s, event) do
    seq = s.sequence + 1

    %{
      s
      | sequence: seq,
        ring:
          Enum.take(
            s.ring ++
              [%{event: Map.put(event, "local_sequence", seq), expires: now() + @history_ms}],
            -@ring
          )
    }
  end

  defp expire_barriers(s, t) do
    {barriers, deadline} =
      Enum.reduce(s.barriers, {s.barriers, nil}, fn {key, {expires, _}}, {kept, earliest} ->
        cond do
          expires <= t -> {Map.delete(kept, key), earliest}
          is_nil(earliest) or expires < earliest -> {kept, expires}
          true -> {kept, earliest}
        end
      end)

    %{s | barriers: barriers, next_barrier_expiry: deadline}
  end

  defp expire(s) do
    t = now()
    s = if s.next_barrier_expiry && s.next_barrier_expiry <= t, do: expire_barriers(s, t), else: s

    # Both lists append in monotonic time with one TTL. Replacements move to
    # the end, and deletions preserve order. Only a prefix can have expired.
    if expired_head?(s.messages, t) or expired_head?(s.ring, t) do
      messages = Enum.drop_while(s.messages, &(&1.expires <= t))
      %{s | messages: messages, sequence: s.sequence + 1, ring: []}
    else
      s
    end
  end

  defp expired_head?([], _), do: false
  defp expired_head?([first | _], t), do: first.expires <= t

  defp snapshot(s),
    do: %{
      "event" => "snapshot",
      "version" => 1,
      "payload" => %{
        "messages" => Enum.map(s.messages, & &1.event),
        "source_states" => Map.values(s.states),
        "cursor" => cursor(s),
        "epoch" => s.epoch
      }
    }

  defp reset(s),
    do: %{
      "event" => "reset",
      "version" => 1,
      "payload" => %{"reason" => "cursor_unavailable", "epoch" => s.epoch}
    }

  defp replay(%{ring: []}, _), do: nil

  defp replay(s, cursor) do
    # Sequences are contiguous within a ring. Any gap clears it first.
    oldest_cursor = hd(s.ring).event["local_sequence"] - 1

    case parse_cursor(cursor) do
      {epoch, seq} when epoch == s.epoch and seq >= oldest_cursor and seq <= s.sequence ->
        s.ring |> Enum.drop(seq - oldest_cursor) |> Enum.map(& &1.event)

      _ ->
        nil
    end
  end

  defp parse_cursor(cursor) when is_binary(cursor) and byte_size(cursor) <= 60 do
    case String.split(cursor, ":") do
      [epoch, seq] ->
        case Integer.parse(seq) do
          {n, ""} when n >= 0 -> {epoch, n}
          _ -> :invalid
        end

      _ ->
        :invalid
    end
  end

  defp parse_cursor(_), do: :invalid
  defp cursor(s), do: "#{s.epoch}:#{s.sequence}"
  defp source(e), do: {e["platform"], e["channel"]}
  defp now, do: System.monotonic_time(:millisecond)
end
