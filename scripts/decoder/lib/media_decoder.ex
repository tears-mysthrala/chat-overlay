defmodule MediaDecoder do
  @moduledoc """
  One job per offline container. Only fixed executable paths and options reach
  the two ports. No network, user-supplied filenames, shell or shared storage.
  """
  @input "/input/blob"
  @png "/output/normalized.png"
  @pcm "/output/audio.raw"
  @wav "/output/normalized.wav"
  @limits %{"image" => 524_288, "audio" => 2_097_152}
  @image_magic <<137, "PNG\r\n", 26, 10>>

  def main do
    # Only arguments after the fixed Erlang -extra boundary are job data.
    case Enum.map(:init.get_plain_arguments(), &List.to_string/1) do
      ["--read-output", category] when is_map_key(@limits, category) ->
        data = read!(destination(category), @limits[category])
        :ok = :io.setopts(:standard_io, encoding: :latin1)
        :ok = IO.binwrite(:stdio, data)
        System.halt(0)

      [category, expected, "--hold"] when is_map_key(@limits, category) ->
        deadline = now() + 9_000
        data = read!(@input, @limits[category])
        if hash(data) != expected, do: reject("input_hash_changed")
        if category == "image", do: reject_animation(data)
        stream = probe(category, deadline)
        bytes = convert(category, stream, deadline)
        :ok = MediaDecoder.Output.validate!(category, bytes)
        if now() >= deadline, do: reject("decoder_timeout")

        {mime, extension} =
          if category == "image", do: {"image/png", ".png"}, else: {"audio/wav", ".wav"}

        IO.puts(
          JSON.encode!(%{
            category: category,
            input_sha256: expected,
            output_sha256: hash(bytes),
            size: byte_size(bytes),
            mime: mime,
            extension: extension
          })
        )

        Process.sleep(3_600_000)
        System.halt(0)

      _ ->
        reject("invalid_job")
    end
  rescue
    _ -> fail("validation_rejected")
  catch
    {:reject, reason} -> fail(reason)
  end

  defp destination("image"), do: @png
  defp destination("audio"), do: @wav
  defp now, do: System.monotonic_time(:millisecond)
  defp hash(data), do: Base.encode16(:crypto.hash(:sha256, data), case: :lower)
  defp reject(reason), do: throw({:reject, reason})

  defp fail(reason) do
    IO.puts(JSON.encode!(%{ok: false, error: reason}))
    System.halt(1)
  end

  # Input is a read-only file bind. The only other files live in this job's
  # private tmpfs. Read only after FFmpeg exits, and verify the opened inode.
  defp read!(path, limit) do
    %File.Stat{type: :regular, size: size, inode: inode} = File.lstat!(path)
    if size < 1 or size > limit, do: reject("invalid_file")

    File.open!(path, [:read, :binary, :raw], fn file ->
      {:ok, info} = :file.read_file_info(file)
      %File.Stat{type: :regular, size: ^size, inode: ^inode} = File.Stat.from_record(info)
      {:ok, data} = :file.read(file, limit + 1)
      if byte_size(data) != size, do: reject("file_changed")
      data
    end)
  end

  # FFprobe may see only the first frame if an animation decoder is absent.
  defp reject_animation(<<@image_magic, chunks::binary>>), do: png_chunks(chunks)
  defp reject_animation(<<"RIFF", _::32, "WEBP", chunks::binary>>), do: webp_chunks(chunks)
  defp reject_animation(_), do: :ok

  defp png_chunks(<<>>), do: :ok

  defp png_chunks(
         <<size::32, type::binary-size(4), _::binary-size(size), _crc::32, rest::binary>>
       ) do
    if type in ["acTL", "fcTL", "fdAT"], do: reject("animated_or_invalid_image")
    png_chunks(rest)
  end

  defp png_chunks(_), do: reject("invalid_image_chunks")

  defp webp_chunks(<<>>), do: :ok

  defp webp_chunks(<<type::binary-size(4), size::little-32, payload::binary>>) do
    if type in ["ANIM", "ANMF"], do: reject("animated_or_invalid_image")
    padded = size + rem(size, 2)
    <<_::binary-size(^padded), rest::binary>> = payload
    webp_chunks(rest)
  end

  defp webp_chunks(_), do: reject("invalid_image_chunks")

  defp probe(category, deadline) do
    args = ~w(-v error -protocol_whitelist file -count_frames -show_streams -show_format -of json)
    doc = command(~c"/usr/local/bin/ffprobe", args ++ [@input], deadline) |> JSON.decode!()

    case {category, doc["streams"]} do
      {"image",
       [%{"codec_type" => "video", "nb_read_frames" => "1", "width" => w, "height" => h}]}
      when w in 1..1024 and h in 1..1024 ->
        :image

      {"audio", [%{"codec_type" => "audio"} = stream]} ->
        case get_in(doc, ["format", "duration"]) || stream["duration"] do
          nil ->
            :audio

          duration ->
            case Float.parse(duration) do
              {seconds, ""} when seconds > 0 and seconds <= 10 -> :audio
              _ -> reject("audio_duration")
            end
        end

      {"image", [_]} ->
        reject("animated_or_invalid_image")

      _ ->
        reject("invalid_streams")
    end
  end

  defp convert("image", :image, deadline) do
    transcode(
      ~w(-map 0:v:0 -frames:v 1 -c:v png -pix_fmt rgba -threads 1 -bitexact -f image2) ++ [@png],
      deadline
    )

    read!(@png, @limits["image"])
  end

  defp convert("audio", :audio, deadline) do
    # Decode the entire stream without -t. Duration metadata can be absent or false.
    transcode(
      ~w(-map 0:a:0 -c:a pcm_s16le -ac 1 -ar 48000 -threads 1 -bitexact -f s16le) ++ [@pcm],
      deadline
    )

    samples = read!(@pcm, 960_000)
    n = byte_size(samples)
    if rem(n, 2) != 0, do: reject("invalid_audio")

    bytes =
      <<"RIFF", n + 36::little-32, "WAVEfmt ", 16::little-32, 1::little-16, 1::little-16,
        48000::little-32, 96000::little-32, 2::little-16, 16::little-16, "data", n::little-32,
        samples::binary>>

    File.write!(@wav, bytes, [:exclusive])
    bytes
  end

  defp transcode(options, deadline) do
    args =
      ~w(-nostdin -v error -xerror -protocol_whitelist file -threads 1 -i) ++
        [@input, "-map_metadata", "-1", "-map_chapters", "-1"] ++ options

    "" = command(~c"/usr/local/bin/ffmpeg", args, deadline)
  end

  defp command(executable, args, deadline) do
    if now() >= deadline, do: reject("decoder_timeout")

    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: args
      ])

    try do
      collect(port, deadline, "")
    after
      if Port.info(port), do: Port.close(port)
    end
  end

  defp collect(port, deadline, acc) do
    remaining = deadline - now()
    if remaining <= 0, do: reject("decoder_timeout")

    receive do
      {^port, {:data, data}} when byte_size(data) + byte_size(acc) <= 65_536 ->
        collect(port, deadline, acc <> data)

      {^port, {:exit_status, 0}} ->
        acc

      {^port, _} ->
        reject("decoder_rejected")
    after
      remaining -> reject("decoder_timeout")
    end
  end
end
