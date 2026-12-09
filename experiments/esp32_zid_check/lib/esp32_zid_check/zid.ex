defmodule Esp32ZidCheck.Zid do
  @moduledoc """
  ZID の表記の変換と、ルーターの管理用 JSON からの ZID の取り出し。

  AtomVM で動かすので、JSON ライブラリや `Base` は使わず、バイナリの
  パターンマッチと `:binary.match/2` だけで書いている。

  ## zenoh-pico の UUID の読み違い

  zenoh-pico（1.10.2 と上流の 1.9.0 以降で確認）の `_z_uuid_to_bytes`
  （`src/utils/uuid.c`）は、4 つ目のハイフンの位置を 16 進の 20 桁目ではなく
  18 桁目として扱う:

      if (i == 8 || i == 12 || i == 16 || i == 18) {   // 18 は 20 の誤り

  そのため 10 バイト目（4 つ目のグループの後半 2 桁）が「1 桁の数字と
  ハイフン」から読まれる。`pico_display/1` はこの読み違いを再現し、
  `workaround/1` は読み違えても正しいバイト列になる文字列を作る。
  """

  @doc """
  UUID のバイト列を、ルーター（Rust 版）が表示するはずの表記にする。

  Rust 版は ZID をバイト列のリトルエンディアンの数として 16 進で表示する
  （先頭の 0 は付けない）。つまり、バイトを逆順に並べた 16 進文字列から
  先頭の 0 を落としたもの。zenoh-pico が UUID を正しく読めた場合の表記。

      iex> expected_display("01234567-89ab-cdef-0123-456789abcdef")
      "efcdab8967452301efcdab8967452301"
  """
  def expected_display(uuid), do: uuid |> hex_to_bytes() |> display()

  @doc """
  UUID 文字列を `:session_zid` に渡したとき、zenoh-pico の読み違いを含めて
  ルーターからどう見えるかを返す。

      iex> pico_display("11223344-5566-7788-99aa-bbccddeeff00")
      "ffeeddccbb0a998877665544332211"
  """
  def pico_display(uuid_str), do: uuid_str |> pico_parse() |> display()

  @doc """
  zenoh-pico が読み違えても `uuid` のとおりのバイト列になる文字列を返す。
  4 つ目のハイフンを 2 桁前にずらした `xxxxxxxx-xxxx-xxxx-xx-xxxxxxxxxxxxxx` の形。
  zenoh-pico のバグが直ると、今度はこの文字列が読み違えられる。

      iex> workaround("01234567-89ab-cdef-0123-456789abcdef")
      "01234567-89ab-cdef-01-23456789abcdef"
  """
  def workaround(uuid) do
    hex = bytes_to_hex(hex_to_bytes(uuid))

    :erlang.iolist_to_binary([
      binary_part(hex, 0, 8),
      ?-,
      binary_part(hex, 8, 4),
      ?-,
      binary_part(hex, 12, 4),
      ?-,
      binary_part(hex, 16, 2),
      ?-,
      binary_part(hex, 18, 14)
    ])
  end

  @doc """
  ルーターの `@/<zid>/router` の JSON から、`"peer":"<ZID>"` の ZID を全部取り出す。
  """
  def peers(json), do: peers(json, [])

  defp peers(bin, acc) do
    case :binary.match(bin, "\"peer\":\"") do
      :nomatch ->
        Enum.reverse(acc)

      {pos, len} ->
        start = pos + len
        rest = binary_part(bin, start, byte_size(bin) - start)

        case :binary.match(rest, "\"") do
          :nomatch ->
            Enum.reverse(acc)

          {q, _} ->
            zid = binary_part(rest, 0, q)
            peers(binary_part(rest, q, byte_size(rest) - q), [zid | acc])
        end
    end
  end

  # --- zenoh-pico の _z_uuid_to_bytes の再現 ---

  # i は 16 進の桁位置（0, 2, ..., 30）。n_dash は読み飛ばしたハイフンの数
  defp pico_parse(str), do: pico_parse(str, 0, 0)

  defp pico_parse(_str, i, _n_dash) when i >= 32, do: []

  defp pico_parse(str, i, n_dash) do
    n_dash = if i in [8, 12, 16, 18], do: n_dash + 1, else: n_dash

    [
      strtoul_hex2(char_at(str, i + n_dash), char_at(str, i + 1 + n_dash))
      | pico_parse(str, i + 2, n_dash)
    ]
  end

  # strtoul("0x" <> c1 <> c2, NULL, 0) と同じく、16 進でない文字で止まる
  defp strtoul_hex2(c1, c2) do
    case {hex_value(c1), hex_value(c2)} do
      {nil, _} -> 0
      {v1, nil} -> v1
      {v1, v2} -> v1 * 16 + v2
    end
  end

  defp char_at(str, pos) when pos < byte_size(str), do: :binary.at(str, pos)
  defp char_at(_str, _pos), do: 0

  # --- 共通 ---

  defp display(bytes), do: bytes |> Enum.reverse() |> bytes_to_hex() |> strip_leading_zeros()

  defp hex_to_bytes(<<>>), do: []
  defp hex_to_bytes(<<?-, rest::binary>>), do: hex_to_bytes(rest)

  defp hex_to_bytes(<<a, b, rest::binary>>),
    do: [hex_value(a) * 16 + hex_value(b) | hex_to_bytes(rest)]

  defp hex_value(c) when c >= ?0 and c <= ?9, do: c - ?0
  defp hex_value(c) when c >= ?a and c <= ?f, do: c - ?a + 10
  defp hex_value(c) when c >= ?A and c <= ?F, do: c - ?A + 10
  defp hex_value(_), do: nil

  defp bytes_to_hex(bytes) do
    :erlang.iolist_to_binary(for b <- bytes, do: <<digit(div(b, 16)), digit(rem(b, 16))>>)
  end

  defp digit(n) when n < 10, do: ?0 + n
  defp digit(n), do: ?a + n - 10

  defp strip_leading_zeros(<<?0, rest::binary>>) when rest != <<>>,
    do: strip_leading_zeros(rest)

  defp strip_leading_zeros(hex), do: hex
end
