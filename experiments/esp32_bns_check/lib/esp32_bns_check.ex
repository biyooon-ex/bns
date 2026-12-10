defmodule Esp32BnsCheck do
  @moduledoc """
  bns を ESP32（M5Stack CoreS3、AtomVM + zenohex_pico）で動かす確認
  （設計メモ 7 章の段階 4）。結果はすべてシリアルに出す。

  1. 起動時に、AtomVM 上での bns の判定と値を出す（`Bns.Platform.atomvm?/0`、
     既定の Zenoh ライブラリ、buid、ZID）。
  2. `Bns.Zid.new/0` で ZID を作り、その ZID でセッションを開き、同じ ZID を
     渡して bns を起動する（設計メモの決定 18、26）。名前は `@blid`。
  3. `@report_ms` ごとに、状態、名前の一覧（キャッシュを使わない）、自分の名前の
     正引き、空きメモリを出す。

  Mac 側では `mac_node.exs` で Zenohex のノードを動かし、互いに引けるかを見る
  （README）。
  """

  alias Esp32BnsCheck.Net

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

    zid = Bns.Zid.new()
    IO.puts("zid: #{zid} (router form #{inspect(Bns.Zid.uuid_to_router_form(zid))})")

    session = open(zid)
    heap("session open")

    {:ok, _pid} = Bns.start_link(session: session, zid: zid, blid: @blid)
    {:ok, buid} = Bns.self_buid()
    IO.puts("bns started: blid #{@blid}, buid #{buid}")
    heap("bns started")

    report(now())
  end

  defp open(zid) do
    case Net.open(zid) do
      {:ok, session} ->
        session

      error ->
        IO.puts("open failed: #{inspect(error)}; retry in 1 s")
        :timer.sleep(1_000)
        open(zid)
    end
  end

  defp report(t0) do
    :timer.sleep(@report_ms)
    IO.puts("--- #{div(now() - t0, 1000)} s ---")
    IO.puts("status: #{inspect(Bns.status())}")

    started = now()
    list = Bns.list(fresh: true)
    IO.puts("list (#{now() - started} ms): #{inspect(list)}")
    IO.puts("buid_of #{@blid}: #{inspect(Bns.buid_of(@blid))}")
    heap("report")
    report(t0)
  end

  defp heap(label) do
    IO.puts("[heap #{label}] free #{:erlang.system_info(:esp32_free_heap_size)}")
  end

  defp now, do: :erlang.monotonic_time(:millisecond)
end
