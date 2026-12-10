defmodule Bns.BuidTest do
  use ExUnit.Case, async: true
  doctest Bns.Buid

  alias Bns.Buid

  test "namespace is uuid_v5(NAMESPACE_URL, the repository URL)" do
    url =
      <<0x6B, 0xA7, 0xB8, 0x11, 0x9D, 0xAD, 0x11, 0xD1, 0x80, 0xB4, 0x00, 0xC0, 0x4F, 0xD4, 0x30,
        0xC8>>

    assert Bns.Zid.uuid_from_bytes(Buid.namespace()) ==
             Buid.uuid_v5(url, "https://github.com/biyooon-ex/bns")
  end

  test "buids are version 5 UUIDs with the RFC variant" do
    buid = Buid.from_seed("seed", "")
    assert Bns.Record.valid_buid?(buid)
    assert <<_::binary-size(14), ?5, _::binary-size(4), v, _::binary>> = buid
    assert v in ~c"89ab"
  end

  test "generate/1 options" do
    assert Buid.generate(device_seed: "s") == {:ok, Buid.from_seed("s", "")}
    assert Buid.generate(device_seed: "s", instance: "2") == {:ok, Buid.from_seed("s", "2")}

    buid = "01234567-89ab-cdef-0123-456789abcdef"
    assert Buid.generate(buid: buid) == {:ok, buid}
    assert Buid.generate(buid: "nope") == {:error, :invalid_buid}
  end

  test "device_seed/0 works on this machine and is stable" do
    assert {:ok, seed} = Buid.device_seed()
    assert is_binary(seed) and seed != ""
    assert Buid.device_seed() == {:ok, seed}
  end
end
