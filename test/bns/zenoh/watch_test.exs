defmodule Bns.Zenoh.WatchTest do
  use ExUnit.Case, async: true

  alias Bns.Zenoh
  alias Bns.Zenoh.Watch

  describe "newer?/2" do
    @t1 "2026-12-11T01:00:00.000000001Z/aa"
    @t2 "2026-12-11T01:00:00.000000002Z/aa"

    test "the first value for a key is newer" do
      assert Watch.newer?(%{timestamp: @t1, payload: "a"}, nil)
    end

    test "by timestamp: later is newer, same and earlier are not" do
      last = %{timestamp: @t1, payload: "a"}
      assert Watch.newer?(%{timestamp: @t2, payload: "a"}, last)
      refute Watch.newer?(%{timestamp: @t1, payload: "b"}, last)
      refute Watch.newer?(%{timestamp: @t1, payload: "b"}, %{timestamp: @t2, payload: "a"})
    end

    test "the same time from another ZID is another value" do
      other = "2026-12-11T01:00:00.000000001Z/bb"
      assert Watch.newer?(%{timestamp: other, payload: "a"}, %{timestamp: @t1, payload: "a"})
    end

    test "without timestamps, by payload" do
      assert Watch.newer?(%{timestamp: nil, payload: "b"}, %{timestamp: nil, payload: "a"})
      refute Watch.newer?(%{timestamp: nil, payload: "a"}, %{timestamp: nil, payload: "a"})
    end
  end

  test "bad options are refused" do
    assert {:error, :invalid_poll_interval} =
             Zenoh.watch(ZenohexPico, make_ref(), "bns/x", self(), poll_interval_ms: 0)

    assert {:error, :invalid_poll_get_timeout} =
             Zenoh.watch(ZenohexPico, make_ref(), "bns/x", self(), poll_get_timeout_ms: :x)
  end

  describe "with zenohd" do
    @describetag :zenohd

    setup do
      # Puts go through a Zenohex session; the storage on bns/** keeps them.
      {:ok, writer} = Bns.Test.Zenohd.open_zenohex()
      on_exit(fn -> Zenohex.Session.close(writer) end)
      prefix = "bns/test/watch/w#{System.unique_integer([:positive])}"
      %{writer: writer, prefix: prefix}
    end

    for zenoh <- [Zenohex, ZenohexPico] do
      @zenoh zenoh

      test "on #{inspect(zenoh)}: current values once, then new ones", ctx do
        %{writer: w, prefix: p} = ctx
        :ok = Zenoh.put(Zenohex, w, "#{p}/a", "1")
        :ok = Zenoh.put(Zenohex, w, "#{p}/b", "2")
        Process.sleep(100)

        session = open(@zenoh)
        {:ok, ref} = Zenoh.watch(@zenoh, session, "#{p}/**", self(), poll_interval_ms: 100)

        assert_receive {:zenoh_watch, ^ref, %{key_expr: k1, payload: v1, timestamp: t}}, 2_000
        assert_receive {:zenoh_watch, ^ref, %{key_expr: k2, payload: v2}}, 2_000
        assert Enum.sort([{k1, v1}, {k2, v2}]) == [{"#{p}/a", "1"}, {"#{p}/b", "2"}]
        assert is_binary(t)

        # Several polls on ZenohexPico; nothing is told twice.
        refute_receive {:zenoh_watch, ^ref, _}, 400

        :ok = Zenoh.put(Zenohex, w, "#{p}/a", "3")
        assert_receive {:zenoh_watch, ^ref, %{key_expr: k, payload: "3"}}, 2_000
        assert k == "#{p}/a"
        refute_receive {:zenoh_watch, ^ref, _}, 400

        :ok = Zenoh.unwatch(ref)
        close(@zenoh, session)
      end

      test "on #{inspect(zenoh)}: deletions are not told", ctx do
        %{writer: w, prefix: p} = ctx
        :ok = Zenoh.put(Zenohex, w, "#{p}/a", "1")
        session = open(@zenoh)
        {:ok, ref} = Zenoh.watch(@zenoh, session, "#{p}/**", self(), poll_interval_ms: 100)
        assert_receive {:zenoh_watch, ^ref, %{payload: "1"}}, 2_000

        :ok = Zenoh.delete(Zenohex, w, "#{p}/a")
        refute_receive {:zenoh_watch, ^ref, _}, 500

        :ok = Zenoh.unwatch(ref)
        close(@zenoh, session)
      end

      test "on #{inspect(zenoh)}: unwatch stops it; so does the exit of pid", ctx do
        %{writer: w, prefix: p} = ctx
        session = open(@zenoh)

        {:ok, ref} = Zenoh.watch(@zenoh, session, "#{p}/**", self(), poll_interval_ms: 100)
        assert Zenoh.set_poll_interval(ref, 200) == :ok
        assert Zenoh.unwatch(ref) == :ok
        refute Process.alive?(ref)
        assert Zenoh.unwatch(ref) == :ok
        assert Zenoh.set_poll_interval(ref, 200) == {:error, :not_found}
        :ok = Zenoh.put(Zenohex, w, "#{p}/a", "1")
        refute_receive {:zenoh_watch, ^ref, _}, 300

        owner = spawn(fn -> receive do: (:stop -> :ok) end)
        {:ok, ref2} = Zenoh.watch(@zenoh, session, "#{p}/**", owner, poll_interval_ms: 100)
        mref = Process.monitor(ref2)
        send(owner, :stop)
        assert_receive {:DOWN, ^mref, :process, _, :normal}, 1_000

        close(@zenoh, session)
      end
    end

    test "on ZenohexPico: set_poll_interval takes effect from the next round", ctx do
      %{writer: w, prefix: p} = ctx
      session = open(ZenohexPico)
      {:ok, ref} = Zenoh.watch(ZenohexPico, session, "#{p}/**", self(), poll_interval_ms: 100)

      # The round already scheduled runs at 100 ms; the ones after wait 3 s.
      :ok = Zenoh.set_poll_interval(ref, 3_000)
      Process.sleep(300)
      :ok = Zenoh.put(Zenohex, w, "#{p}/a", "1")
      refute_receive {:zenoh_watch, ^ref, _}, 1_000

      :ok = Zenoh.set_poll_interval(ref, 100)
      assert_receive {:zenoh_watch, ^ref, %{payload: "1"}}, 4_000

      :ok = Zenoh.unwatch(ref)
      close(ZenohexPico, session)
    end
  end

  defp open(Zenohex) do
    {:ok, s} = Bns.Test.Zenohd.open_zenohex()
    s
  end

  defp open(ZenohexPico) do
    {:ok, s} = Bns.Test.Zenohd.open_pico(Bns.Zid.new())
    s
  end

  defp close(Zenohex, s), do: Zenohex.Session.close(s)
  defp close(ZenohexPico, s), do: ZenohexPico.Session.close(s)
end
