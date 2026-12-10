defmodule Bns.ZenohTest do
  use ExUnit.Case, async: true
  doctest Bns.Zenoh
  doctest Bns.Liveness

  alias Bns.{Liveness, Zenoh}

  test "default_impl/0 is Zenohex on the BEAM" do
    assert Zenoh.default_impl() == Zenohex
  end

  test "ZenohexPico has no delete and no zid" do
    assert Zenoh.delete(ZenohexPico, :session, "k") == {:error, :unsupported}
    assert Zenoh.zid(ZenohexPico, :session) == {:error, :unsupported}
  end

  describe "with zenohd" do
    @describetag :zenohd

    setup do
      {:ok, session} = Bns.Test.Zenohd.open_zenohex()
      on_exit(fn -> Zenohex.Session.close(session) end)
      # Each test uses its own name so that async tests do not see each other.
      %{session: session, name: "t#{System.unique_integer([:positive])}"}
    end

    test "put, get and delete a record through the storage", %{session: s, name: name} do
      buid = Bns.Zid.new()
      {:ok, key} = Bns.Record.key("name", name, buid)
      {:ok, selector} = Bns.Record.forward_selector("name", name)

      assert Zenoh.get(Zenohex, s, selector, 1000) == {:ok, []}

      assert :ok = Zenoh.put(Zenohex, s, key, ~s({"zid":"x"}))
      Process.sleep(100)

      assert {:ok, [%{key_expr: ^key, payload: ~s({"zid":"x"}), timestamp: ts}]} =
               Zenoh.get(Zenohex, s, selector, 1000)

      # The storage stamps the time with 9 fractional digits in UTC.
      assert <<_::binary-size(19), ?., _::binary-size(9), ?Z>> = Zenoh.timestamp_time(ts)

      assert :ok = Zenoh.delete(Zenohex, s, key)
      Process.sleep(100)
      assert Zenoh.get(Zenohex, s, selector, 1000) == {:ok, []}
    end

    test "the session's own ZID is in the live set", %{session: s} do
      assert {:ok, zid} = Zenoh.zid(Zenohex, s)
      assert {:ok, live} = Liveness.live_zids(Zenohex, s, 1000)
      assert MapSet.member?(live, zid)
    end

    test "a closed session leaves the live set", %{session: s} do
      {:ok, other} = Bns.Test.Zenohd.open_zenohex()
      {:ok, other_zid} = Zenoh.zid(Zenohex, other)

      {:ok, live} = Liveness.live_zids(Zenohex, s, 1000)
      assert MapSet.member?(live, other_zid)

      :ok = Zenohex.Session.close(other)
      Process.sleep(200)

      {:ok, live} = Liveness.live_zids(Zenohex, s, 1000)
      refute MapSet.member?(live, other_zid)
    end

    test "a ZID given in the config shows on the router in router form", %{session: s} do
      # Rust zenoh takes the router form as its config value.
      {:ok, router_form} = Bns.Zid.uuid_to_router_form(Bns.Zid.new())

      {:ok, other} =
        Zenohex.Session.open(
          ~s({mode: "client", id: "#{router_form}", connect: {endpoints: ["#{Bns.Test.Zenohd.endpoint()}"]}, scouting: {multicast: {enabled: false}}})
        )

      on_exit(fn -> Zenohex.Session.close(other) end)
      assert Zenoh.zid(Zenohex, other) == {:ok, router_form}
      {:ok, live} = Liveness.live_zids(Zenohex, s, 1000)
      assert MapSet.member?(live, router_form)
    end
  end
end
