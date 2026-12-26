defmodule MediaDecoder.Output do
  @moduledoc false

  @png_signature <<137, 80, 78, 71, 13, 10, 26, 10>>
  @image_limit 512 * 1024
  @audio_limit 2 * 1024 * 1024
  @dimension_limit 1024
  @max_audio_data_size 48_000 * 10 * 2

  @spec validate!(String.t(), binary()) :: :ok
  def validate!("image", bytes)
      when is_binary(bytes) and byte_size(bytes) in 1..@image_limit do
    validate_png!(bytes)
  end

  def validate!("audio", bytes)
      when is_binary(bytes) and byte_size(bytes) in 1..@audio_limit do
    validate_wav!(bytes)
  end

  def validate!(_category, _bytes), do: raise(ArgumentError, "output_size")

  defp validate_wav!(
         <<"RIFF", riff_size::32-little, "WAVEfmt ", 16::32-little, 1::16-little, 1::16-little,
           48_000::32-little, 96_000::32-little, 2::16-little, 16::16-little, "data",
           data_size::32-little, samples::binary>>
       )
       when riff_size == data_size + 36 and data_size == byte_size(samples) and
              data_size in 2..@max_audio_data_size and rem(data_size, 2) == 0,
       do: :ok

  defp validate_wav!(_bytes), do: raise(ArgumentError, "output_audio_format")

  defp validate_png!(<<@png_signature, bytes::binary>>) do
    case read_chunk!(bytes) do
      {"IHDR", <<width::32, height::32, 8, 6, 0, 0, 0>>, rest}
      when width in 1..@dimension_limit and height in 1..@dimension_limit ->
        compressed = rest |> read_chunk!() |> skip_physical_dimensions!() |> png_data!([])
        stride = 1 + width * 4
        pixels = inflate_pixels!(compressed, stride * height)

        Enum.each(0..(height - 1), fn row ->
          if :binary.at(pixels, row * stride) > 4 do
            raise ArgumentError, "output_png_filter"
          end
        end)

      _ ->
        raise ArgumentError, "output_png_header"
    end
  end

  defp validate_png!(_bytes), do: raise(ArgumentError, "output_image_format")

  defp read_chunk!(
         <<length::32, kind::binary-size(4), payload::binary-size(length), crc::32, rest::binary>>
       ) do
    if :erlang.crc32([kind, payload]) != crc do
      raise ArgumentError, "output_png_crc"
    end

    {kind, payload, rest}
  end

  defp read_chunk!(_bytes), do: raise(ArgumentError, "output_png_chunk")

  defp skip_physical_dimensions!({"pHYs", <<_x::32, _y::32, unit>>, rest})
       when unit in 0..1,
       do: read_chunk!(rest)

  defp skip_physical_dimensions!(chunk), do: chunk

  defp png_data!({"IDAT", <<>>, rest}, compressed), do: png_data!(read_chunk!(rest), compressed)

  defp png_data!({"IDAT", payload, rest}, compressed) do
    png_data!(read_chunk!(rest), [payload | compressed])
  end

  defp png_data!({"IEND", <<>>, <<>>}, [_ | _] = compressed), do: Enum.reverse(compressed)
  defp png_data!(_chunk, _compressed), do: raise(ArgumentError, "output_png_order")

  defp inflate_pixels!(compressed, expected) do
    decoder = :zlib.open()

    try do
      # OTP's default end-of-stream mode discards trailing compressed bytes.
      :ok = :zlib.inflateInit(decoder, 15, :error)
      chunks = inflate_chunks!(decoder, :zlib.safeInflate(decoder, compressed), expected, [])
      # safeInflate's :finished means its input queue drained. Confirm the zlib stream ended.
      :ok = :zlib.inflateEnd(decoder)
      IO.iodata_to_binary(chunks)
    catch
      :error, :data_error -> raise ArgumentError, "output_png_pixels"
    after
      :zlib.close(decoder)
    end
  end

  defp inflate_chunks!(_decoder, {:need_dictionary, _, _}, _remaining, _chunks) do
    raise ArgumentError, "output_png_pixels"
  end

  defp inflate_chunks!(decoder, {status, output}, remaining, chunks) do
    remaining = remaining - :erlang.iolist_size(output)

    case {status, remaining} do
      {:continue, left} when left >= 0 ->
        inflate_chunks!(decoder, :zlib.safeInflate(decoder, []), left, [output | chunks])

      {:finished, 0} ->
        Enum.reverse([output | chunks])

      _ ->
        raise ArgumentError, "output_png_pixels"
    end
  end
end
