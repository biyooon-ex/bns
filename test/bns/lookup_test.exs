defmodule Bns.LookupTest do
  use ExUnit.Case, async: true
  doctest Bns.Lookup

  alias Bns.Lookup

  defp r(blid, buid, zid, sec),
    do: %{blid: blid, buid: buid, zid: zid, time: "2026-01-01T00:00:0#{sec}.000000000Z"}

  test "the older record wins a name (decision 14)" do
    live = MapSet.new(["z1", "z2"])
    t = Lookup.resolve([r("a", "b2", "z2", 2), r("a", "b1", "z1", 1)], live)
    assert t.by_blid == %{"a" => "b1"}
  end

  test "equal times go to the smaller buid" do
    live = MapSet.new(["z1", "z2"])
    t = Lookup.resolve([r("a", "b2", "z2", 1), r("a", "b1", "z1", 1)], live)
    assert t.by_blid == %{"a" => "b1"}
  end

  test "a dead holder does not keep the name (decision 11)" do
    live = MapSet.new(["z2"])
    t = Lookup.resolve([r("a", "b1", "z1", 1), r("a", "b2", "z2", 2)], live)
    assert t.by_blid == %{"a" => "b2"}
  end

  test "only the newest record of a buid counts (decision 15)" do
    # b1 was "a", then renamed itself "c" without deleting "a".
    live = MapSet.new(["z1", "z2"])

    t =
      Lookup.resolve([r("a", "b1", "z1", 1), r("c", "b1", "z1", 3), r("a", "b2", "z2", 2)], live)

    assert t.by_blid == %{"a" => "b2", "c" => "b1"}
    assert t.by_buid == %{"b1" => "c", "b2" => "a"}
  end

  test "a buid whose newest record is dead is gone, even if an older one is live" do
    live = MapSet.new(["z-old"])
    t = Lookup.resolve([r("a", "b1", "z-old", 1), r("c", "b1", "z-new", 2)], live)
    assert t.by_blid == %{}
  end

  test "lookups without a server" do
    assert Bns.buid_of("a", server: :bns_not_started) == {:error, :not_started}
    assert Bns.self_buid(:bns_not_started) == {:error, :not_started}
  end
end
