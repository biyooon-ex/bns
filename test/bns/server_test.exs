defmodule Bns.ServerTest do
  use ExUnit.Case, async: true

  @moduletag :zenohd

  # Short intervals so that the tests run in seconds.
  @fast [timeout: 500, check_interval: 300, retry_interval: 200, settle: 100]

  # Starts one bns "node": its own session and its own server. `zenoh` is
  # Zenohex or ZenohexPico; a ZenohexPico node opens its session with a ZID
  # from Bns.Zid.new/0 and passes it to bns, as on AtomVM (decision 18).
  defp start_node(zenoh, opts) do
    {session, session_opts} = open_session(zenoh)
    server = :"bns_test_#{System.unique_integer([:positive])}"
    seed = Keyword.get(opts, :device_seed, "seed-#{server}")

    opts =
      @fast
      |> Keyword.merge(opts)
      |> Keyword.merge(session_opts)
      |> Keyword.merge(session: session, zenoh: zenoh, name: server, device_seed: seed)

    pid = start_supervised!(Supervisor.child_spec({Bns.Server, opts}, id: server))
    {:ok, buid} = Bns.self_buid(server)
    %{server: server, session: session, zenoh: zenoh, pid: pid, buid: buid}
  end

  defp open_session(Zenohex) do
    {:ok, session} = Bns.Test.Zenohd.open_zenohex()
    {session, []}
  end

  defp open_session(ZenohexPico) do
    zid = Bns.Zid.new()
    {:ok, session} = Bns.Test.Zenohd.open_pico(zid)
    {session, [zid: zid]}
  end

  defp stop_node(node) do
    :ok = stop_supervised(node.server)

    case node.zenoh do
      Zenohex -> :ok = Zenohex.Session.close(node.session)
      ZenohexPico -> :ok = ZenohexPico.Session.close(node.session)
    end
  end

  defp await_status(server, expected, tries \\ 50) do
    case Bns.status(server) do
      status when status == expected ->
        status

      status when tries == 0 ->
        flunk("status of #{server} is #{inspect(status)}, expected #{inspect(expected)}")

      _ ->
        Process.sleep(50)
        await_status(server, expected, tries - 1)
    end
  end

  defp unique_name, do: "t#{System.unique_integer([:positive])}"

  for zenoh <- [Zenohex, ZenohexPico] do
    describe "on #{inspect(zenoh)}" do
      @zenoh zenoh

      test "a node claims its name; others look it up both ways" do
        name = unique_name()
        a = start_node(@zenoh, blid: name)
        b = start_node(@zenoh, [])

        await_status(a.server, :registered)
        assert Bns.status(b.server) == :lookup_only

        assert Bns.buid_of(name, server: b.server, fresh: true) == {:ok, a.buid}
        assert Bns.blid_of(a.buid, server: b.server) == {:ok, name}
        assert {:ok, list} = Bns.list(server: b.server)
        assert {name, a.buid} in list
        assert Bns.buid_of("nobody-#{name}", server: b.server) == {:error, :not_found}
      end

      test "a second node with the same name does not take it" do
        name = unique_name()
        a = start_node(@zenoh, blid: name)
        await_status(a.server, :registered)

        b = start_node(@zenoh, blid: name)
        await_status(b.server, {:conflict, {:name_taken, a.buid}})
        assert Bns.buid_of(name, server: b.server, fresh: true) == {:ok, a.buid}
        assert Bns.status(a.server) == :registered
      end

      test "two nodes claiming the same name at once: exactly one wins" do
        name = unique_name()
        nodes = for _ <- 1..3, do: start_node(@zenoh, blid: name)
        Process.sleep(1_000)

        statuses = Enum.map(nodes, &Bns.status(&1.server))
        assert Enum.count(statuses, &(&1 == :registered)) == 1
        [winner] = for {n, :registered} <- Enum.zip(nodes, statuses), do: n
        assert Enum.count(statuses, &(&1 == {:conflict, {:name_taken, winner.buid}})) == 2
        assert Bns.buid_of(name, server: winner.server, fresh: true) == {:ok, winner.buid}
      end

      test "the name passes on when its holder goes away" do
        name = unique_name()
        a = start_node(@zenoh, blid: name)
        await_status(a.server, :registered)
        b = start_node(@zenoh, blid: name)
        await_status(b.server, {:conflict, {:name_taken, a.buid}})

        stop_node(a)
        await_status(b.server, :registered)
        assert Bns.buid_of(name, server: b.server, fresh: true) == {:ok, b.buid}
      end

      test "two nodes with the same buid: the second one stands back" do
        seed = "dup-#{unique_name()}"
        a = start_node(@zenoh, blid: unique_name(), device_seed: seed)
        await_status(a.server, :registered)

        b = start_node(@zenoh, blid: unique_name(), device_seed: seed)
        assert b.buid == a.buid
        await_status(b.server, {:conflict, :duplicate_buid})
        assert Bns.status(a.server) == :registered
      end

      test "a restart under a new name drops the old name" do
        seed = "rename-#{unique_name()}"
        old = unique_name()
        new = unique_name()

        a = start_node(@zenoh, blid: old, device_seed: seed)
        await_status(a.server, :registered)
        stop_node(a)

        a2 = start_node(@zenoh, blid: new, device_seed: seed)
        await_status(a2.server, :registered)
        assert Bns.buid_of(new, server: a2.server, fresh: true) == {:ok, a2.buid}
        assert Bns.buid_of(old, server: a2.server) == {:error, :not_found}
      end

      test "the cache is used until fresh: true" do
        name = unique_name()
        b = start_node(@zenoh, cache_ttl: 60_000)
        assert Bns.buid_of(name, server: b.server) == {:error, :not_found}

        a = start_node(@zenoh, blid: name)
        await_status(a.server, :registered)

        assert Bns.buid_of(name, server: b.server) == {:error, :not_found}
        assert Bns.buid_of(name, server: b.server, fresh: true) == {:ok, a.buid}
        assert Bns.buid_of(name, server: b.server) == {:ok, a.buid}
      end

      test "a record lost from the storage is put again (decision 16)" do
        name = unique_name()
        a = start_node(@zenoh, blid: name)
        await_status(a.server, :registered)

        # Stands in for a zenohd restart, which empties the memory storage.
        {:ok, key} = Bns.Record.key("name", name, a.buid)
        # ZenohexPico cannot delete, so delete through a Zenohex session.
        {:ok, other} = Bns.Test.Zenohd.open_zenohex()
        :ok = Zenohex.Session.delete(other, key)
        Zenohex.Session.close(other)
        Process.sleep(50)
        assert Bns.buid_of(name, server: a.server, fresh: true) == {:error, :not_found}

        Process.sleep(600)
        assert Bns.buid_of(name, server: a.server, fresh: true) == {:ok, a.buid}
      end
    end
  end

  test "Zenohex and ZenohexPico nodes see each other" do
    a = start_node(Zenohex, blid: unique_name())
    p = start_node(ZenohexPico, blid: unique_name())
    await_status(a.server, :registered)
    await_status(p.server, :registered)

    {:ok, a_name} = Bns.blid_of(a.buid, server: a.server)
    {:ok, p_name} = Bns.blid_of(p.buid, server: p.server)
    assert Bns.buid_of(p_name, server: a.server, fresh: true) == {:ok, p.buid}
    assert Bns.buid_of(a_name, server: p.server, fresh: true) == {:ok, a.buid}
  end

  test "a ZenohexPico node and a Zenohex node with the same name: one wins" do
    name = unique_name()
    a = start_node(Zenohex, blid: name)
    await_status(a.server, :registered)
    p = start_node(ZenohexPico, blid: name)
    await_status(p.server, {:conflict, {:name_taken, a.buid}})
  end

  test "start_link rejects bad options" do
    Process.flag(:trap_exit, true)
    {:ok, session} = Bns.Test.Zenohd.open_zenohex()

    assert {:error, {:missing_option, :session}} = Bns.Server.start_link(name: :bns_bad1)

    assert {:error, :invalid_blid} =
             Bns.Server.start_link(session: session, blid: "a/b", name: :bns_bad2)

    assert {:error, :invalid_blid} =
             Bns.Server.start_link(
               session: session,
               blid: "386066b2-b972-5297-8d92-81cd5464fe35",
               name: :bns_bad4
             )

    assert {:error, :zid_required} =
             Bns.Server.start_link(
               session: session,
               blid: "x",
               zenoh: ZenohexPico,
               name: :bns_bad3,
               device_seed: "s"
             )

    Zenohex.Session.close(session)
  end
end
