defmodule Esp32BnsCheck do
  @moduledoc """
  bns を ESP32（M5Stack CoreS3、AtomVM + zenohex_pico）で動かす確認
  （設計メモ 7 章の段階 4）。結果はすべてシリアルに出す。

  1. 起動時に、AtomVM 上での bns の判定と値を出す（`Bns.Platform.atomvm?/0`、
     既定の Zenoh ライブラリ、buid、ZID）。
  2. `one_for_all` の Supervisor の下に、セッションを持つ
     `Esp32BnsCheck.ZenohSession`、bns、watch を使う `Esp32BnsCheck.Inbox` を
     この順に並べる（設計メモの決定 30）。bns には `:session` と `:zid` を
     `{M, F, A}` で渡す。名前は `@blid`。
  3. `@report_ms` ごとに、状態、名前の一覧（キャッシュを使わない）、自分の名前の
     正引き、空きメモリを出す。
  4. `Esp32BnsCheck.Inbox` が `Bns.Zenoh.watch/5` で受けた値を出す（決定 32）。

  Mac 側では `mac_node.exs` で Zenohex のノードを動かし、互いに引けるかを見る
  （README）。
  """

  alias Esp32BnsCheck.{Inbox, Net, ZenohSession}

  @blid "cores3"
  @report_ms 10_000

  def start do
    IO.puts("=== bns check on ESP32 (router #{Net.router()}) ===")
    heap("boot")

    IO.puts("atomvm?: #{inspect(Bns.Platform.atomvm?())}")
    IO.puts("default zenoh: #{inspect(Bns.Zenoh.default_impl())}")
    IO.puts("device_seed: #{inspect(Bns.Buid.device_seed())}")

    :ok = Net.connect_wifi()
    IO.puts("WiFi ready")

    children = [
      ZenohSession,
      {Bns, session: {ZenohSession, :session, []}, zid: {ZenohSession, :zid, []}, blid: @blid},
      {Inbox, poll_interval_ms: 1_000}
    ]

    {:ok, _sup} = Supervisor.start_link(children, strategy: :one_for_all)
    zid = ZenohSession.zid()
    IO.puts("zid: #{zid} (router form #{inspect(Bns.Zid.uuid_to_router_form(zid))})")
    {:ok, buid} = Bns.self_buid()
    IO.puts("bns started: blid #{@blid}, buid #{buid}")
    heap("supervisor started")

    report(now())
  end

  defp report(t0) do
    :timer.sleep(@report_ms)
    IO.puts("--- #{div(now() - t0, 1000)} s ---")
    IO.puts("status: #{inspect(Bns.status())}")

    started = now()
    list = Bns.list(fresh: true)
    IO.puts("list (#{now() - started} ms): #{inspect(list)}")
    IO.puts("buid_of #{@blid}: #{inspect(Bns.buid_of(@blid))}")
    IO.puts("zid: #{ZenohSession.zid()}")
    heap("report")
    report(t0)
  end

  defp heap(label) do
    IO.puts("[heap #{label}] free #{:erlang.system_info(:esp32_free_heap_size)}")
  end

  defp now, do: :erlang.monotonic_time(:millisecond)
end
