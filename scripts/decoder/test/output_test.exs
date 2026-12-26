defmodule MediaDecoder.OutputTest do
  use ExUnit.Case, async: true

  alias MediaDecoder.Output

  @png_signature <<137, 80, 78, 71, 13, 10, 26, 10>>
  @pixels <<0, 0, 0, 0, 0>>
  @wav_format <<1::16-little, 1::16-little, 48_000::32-little, 96_000::32-little, 2::16-little,
                16::16-little>>

  test "accepts RGBA PNG with physical dimensions and consecutive IDAT chunks" do
    rows = for filter <- 0..4, into: <<>>, do: <<filter, 1, 2, 3, 255>>
    <<first::binary-size(4), rest::binary>> = :zlib.compress(rows)

    bytes =
      png([
        header(1, 5),
        chunk("pHYs", <<2_835::32, 2_835::32, 1>>),
        chunk("IDAT", first),
        chunk("IDAT", <<>>),
        chunk("IDAT", rest),
        chunk("IEND", <<>>)
      ])

    assert :ok = Output.validate!("image", bytes)
  end

  test "accepts the maximum PNG dimensions and drains multiple inflate chunks" do
    rows = :binary.copy(<<0, 0::size(1024 * 32)>>, 1024)
    bytes = image(:zlib.compress(rows), 1024, 1024)

    assert :ok = Output.validate!("image", bytes)
  end

  test "rejects a wrong signature and a mismatched chunk CRC" do
    bytes = image(:zlib.compress(@pixels))
    <<_signature::binary-size(8), rest::binary>> = bytes
    size = byte_size(bytes) - 1
    <<prefix::binary-size(^size), crc_byte>> = bytes

    assert_raise ArgumentError, "output_image_format", fn ->
      Output.validate!("image", "bad PNG!" <> rest)
    end

    assert_raise ArgumentError, "output_png_crc", fn ->
      Output.validate!("image", <<prefix::binary, Bitwise.bxor(crc_byte, 1)>>)
    end
  end

  test "rejects misplaced, duplicate, unknown and malformed PNG chunks" do
    ihdr = header(1, 1)
    idat = chunk("IDAT", :zlib.compress(@pixels))
    iend = chunk("IEND", <<>>)
    phys = chunk("pHYs", <<1::32, 1::32, 0>>)

    for chunks <- [
          [idat, ihdr, iend],
          [ihdr, ihdr, idat, iend],
          [ihdr, phys, phys, idat, iend],
          [ihdr, idat, phys, iend],
          [ihdr, idat, phys, idat, iend],
          [ihdr, chunk("pHYs", <<0>>), idat, iend],
          [ihdr, chunk("pHYs", <<1::32, 1::32, 2>>), idat, iend],
          [ihdr, chunk("tEXt", <<0>>), idat, iend],
          [ihdr, chunk("IDAT", <<>>), iend],
          [ihdr, idat],
          [ihdr, idat, chunk("IEND", <<0>>)],
          [ihdr, idat, iend, <<0>>],
          [ihdr, <<0xFFFFFFFF::32, "IDAT", 0::32>>, iend]
        ] do
      assert_raise ArgumentError, fn -> Output.validate!("image", png(chunks)) end
    end
  end

  test "rejects invalid PNG dimensions and pixel modes" do
    for ihdr <- [
          header(0, 1),
          header(1, 0),
          header(1025, 1),
          header(1, 1025),
          header(0xFFFFFFFF, 0xFFFFFFFF),
          chunk("IHDR", <<1::32, 1::32, 16, 6, 0, 0, 0>>),
          chunk("IHDR", <<1::32, 1::32, 8, 2, 0, 0, 0>>),
          chunk("IHDR", <<1::32, 1::32, 8, 6, 1, 0, 0>>),
          chunk("IHDR", <<1::32, 1::32, 8, 6, 0, 1, 0>>),
          chunk("IHDR", <<1::32, 1::32, 8, 6, 0, 0, 1>>)
        ] do
      bytes = png([ihdr, chunk("IDAT", :zlib.compress(@pixels)), chunk("IEND", <<>>)])
      assert_raise ArgumentError, "output_png_header", fn -> Output.validate!("image", bytes) end
    end
  end

  test "rejects truncated or malformed zlib streams and extra compressed data" do
    compressed = :zlib.compress(@pixels)
    size = byte_size(compressed) - 1
    <<short::binary-size(^size), last>> = compressed
    wrong_checksum = <<short::binary, Bitwise.bxor(last, 1)>>

    for data <- [
          short,
          <<0, 1, 2>>,
          wrong_checksum,
          compressed <> <<0>>,
          compressed <> compressed
        ] do
      assert_raise ArgumentError, "output_png_pixels", fn ->
        Output.validate!("image", image(data))
      end
    end

    bytes =
      png([
        header(1, 1),
        chunk("IDAT", compressed),
        chunk("IDAT", <<0>>),
        chunk("IEND", <<>>)
      ])

    assert_raise ArgumentError, "output_png_pixels", fn -> Output.validate!("image", bytes) end
  end

  test "rejects deviations from the exact inflated size, including highly compressible data" do
    for data <- [<<0, 0, 0, 0>>, @pixels <> <<0>>, :binary.copy(@pixels, 20_000)] do
      assert_raise ArgumentError, "output_png_pixels", fn ->
        Output.validate!("image", image(:zlib.compress(data)))
      end
    end
  end

  test "rejects invalid filter bytes on later rows" do
    bytes = image(:zlib.compress(@pixels <> <<5, 1, 2, 3, 4>>), 1, 2)
    assert_raise ArgumentError, "output_png_filter", fn -> Output.validate!("image", bytes) end
  end

  test "accepts one complete PCM frame and the ten-second WAV boundary" do
    assert :ok = Output.validate!("audio", wave(<<0, 0>>))
    assert :ok = Output.validate!("audio", wave(:binary.copy(<<0, 0>>, 480_000)))
  end

  test "rejects empty, partial or excessive PCM and sizes inconsistent with the bytes" do
    samples = <<0, 0>>
    valid = wave(samples)
    <<_::binary-size(8), riff_body::binary>> = valid
    <<data_header::binary-size(40), _::32-little, ^samples::binary>> = valid

    for bytes <- [
          wave(<<>>),
          wave(<<0>>),
          wave(:binary.copy(samples, 480_001)),
          "RIFF" <> <<0xFFFFFFFF::32-little>> <> riff_body,
          data_header <> <<0xFFFFFFFF::32-little>> <> samples,
          binary_part(valid, 0, byte_size(valid) - 1),
          valid <> <<0, 0>>
        ] do
      assert_raise ArgumentError, fn -> Output.validate!("audio", bytes) end
    end
  end

  test "rejects noncanonical WAV fields and chunks" do
    format = wav_chunk("fmt ", @wav_format)
    data = wav_chunk("data", <<0, 0>>)

    for {offset, byte} <- [{0, 3}, {2, 2}, {4, 0}, {8, 1}, {12, 4}, {14, 8}] do
      <<prefix::binary-size(^offset), _old, suffix::binary>> = @wav_format
      invalid_format = wav_chunk("fmt ", <<prefix::binary, byte, suffix::binary>>)

      assert_raise ArgumentError, fn ->
        Output.validate!("audio", riff([invalid_format, data]))
      end
    end

    for chunks <- [
          [data, format],
          [format, format, data],
          [format, data, data],
          [format, wav_chunk("JUNK", <<>>), data],
          [wav_chunk("fmt ", @wav_format <> <<0, 0>>), data],
          [format]
        ] do
      assert_raise ArgumentError, fn -> Output.validate!("audio", riff(chunks)) end
    end
  end

  test "rejects unknown categories, non-binaries, and oversized outputs" do
    for {category, bytes} <- [
          {"video", <<0>>},
          {"image", []},
          {"audio", <<0::1>>},
          {"image", <<>>},
          {"audio", <<>>},
          {"image", :binary.copy(<<0>>, 524_289)},
          {"audio", :binary.copy(<<0>>, 2_097_153)}
        ] do
      assert_raise ArgumentError, "output_size", fn -> Output.validate!(category, bytes) end
    end
  end

  defp image(compressed, width \\ 1, height \\ 1) do
    png([header(width, height), chunk("IDAT", compressed), chunk("IEND", <<>>)])
  end

  defp png(chunks), do: IO.iodata_to_binary([@png_signature | chunks])

  defp header(width, height), do: chunk("IHDR", <<width::32, height::32, 8, 6, 0, 0, 0>>)

  defp chunk(kind, payload) do
    <<byte_size(payload)::32, kind::binary, payload::binary, :erlang.crc32([kind, payload])::32>>
  end

  defp wave(samples), do: riff([wav_chunk("fmt ", @wav_format), wav_chunk("data", samples)])

  defp riff(chunks) do
    body = IO.iodata_to_binary(["WAVE" | chunks])
    <<"RIFF", byte_size(body)::32-little, body::binary>>
  end

  defp wav_chunk(kind, payload) do
    <<kind::binary, byte_size(payload)::32-little, payload::binary>>
  end
end
