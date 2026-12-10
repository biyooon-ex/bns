defmodule Bns.ZidTest do
  use ExUnit.Case, async: true
  doctest Bns.Zid

  alias Bns.Zid

  test "new/0 makes UUIDs with the high 4 bits of byte 9 cleared" do
    for _ <- 1..200 do
      uuid = Zid.new()
      assert Bns.Record.valid_buid?(uuid)
      {:ok, <<_::binary-size(9), b9, _::binary>>} = Zid.uuid_to_bytes(uuid)
      assert b9 < 0x10
    end
  end

  test "new/0 gives different values" do
    assert Zid.new() != Zid.new()
  end

  test "zenoh-pico reads new/0's UUIDs the same with and without the UUID fix" do
    for _ <- 1..50 do
      uuid = Zid.new()
      assert buggy_pico_parse(uuid) == elem(Zid.uuid_to_bytes(uuid), 1)
    end

    # The UUID from design notes 2.3 has a high digit in byte 9, so the
    # unfixed parser reads it differently: 0x23 becomes 0x03.
    uuid = "01234567-89ab-cdef-0123-456789abcdef"
    assert <<_::binary-size(9), 0x03, _::binary>> = buggy_pico_parse(uuid)
  end

  test "router_form/1 keeps at least one digit" do
    assert Zid.router_form(<<0::128>>) == "0"
    assert Zid.router_form(<<0::120, 1>>) == "1" <> String.duplicate("0", 30)
  end

  test "uuid_to_bytes/1 accepts uppercase and rejects bad hex" do
    assert {:ok, _} = Zid.uuid_to_bytes("01234567-89AB-CDEF-0123-456789ABCDEF")
    assert Zid.uuid_to_bytes("0123456g-89ab-cdef-0123-456789abcdef") == :error
  end

  # A port of _z_uuid_to_bytes from zenoh-pico 1.10.2 (src/utils/uuid.c),
  # with the `i == 18` reported in eclipse-zenoh/zenoh-pico#1229.
  defp buggy_pico_parse(uuid) do
    {bytes, _} =
      Enum.reduce(0..15, {<<>>, 0}, fn k, {acc, n_dash} ->
        i = 2 * k
        n_dash = if i in [8, 12, 16, 18], do: n_dash + 1, else: n_dash
        {acc <> <<strtoul_hex(binary_part(uuid, i + n_dash, 2))>>, n_dash}
      end)

    bytes
  end

  # strtoul("0x" <> pair, NULL, 0) stops at the first non-hex character.
  defp strtoul_hex(pair) do
    pair
    |> String.to_charlist()
    |> Enum.take_while(&(&1 in ?0..?9 or &1 in ?a..?f or &1 in ?A..?F))
    |> case do
      [] -> 0
      digits -> List.to_integer(digits, 16)
    end
  end
end
