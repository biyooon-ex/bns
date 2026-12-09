defmodule Esp32ZidCheck.Net do
  @moduledoc """
  Wi-Fi への接続と、ZID を指定した Zenoh セッションの open。

  Wi-Fi の扱いは zenohex_coreS3_check の `Net` と同じ（SSID とパスワードは
  AtomVM の NVS から読み、切れたら少し待ってつなぎ直す）。
  接続先の Zenoh ルータは `@router` で決め打ちしている。
  """

  @compile {:no_warn_undefined, [:esp, :network]}

  # 接続先の zenohd。README の「接続先を設定する」を参照
  @router "tcp/192.168.10.110:7447"
  # IP アドレスが取れるまで、この間隔で「待っている」と表示する
  @wifi_log_ms 10_000
  # Wi-Fi が切れたときに、つなぎ直すまでの時間
  @wifi_retry_ms 2_000

  def router, do: @router

  @doc """
  `zid`（UUID 形式の文字列）を ZID に指定して、client モードのセッションを開く。
  """
  def open(zid) do
    with {:ok, config} <- ZenohexPico.Config.default(),
         {:ok, config} <- ZenohexPico.Config.insert(config, :mode, "client"),
         {:ok, config} <- ZenohexPico.Config.insert(config, :connect, @router),
         {:ok, config} <- ZenohexPico.Config.insert(config, :session_zid, zid) do
      ZenohexPico.Session.open(config)
    end
  end

  @doc """
  Wi-Fi に接続し、IP アドレスが取れるまで待つ。
  """
  def connect_wifi do
    with {:ok, ssid} <- :esp.nvs_fetch_binary(:atomvm, :sta_ssid),
         {:ok, psk} <- :esp.nvs_fetch_binary(:atomvm, :sta_psk) do
      me = self()

      {:ok, _} =
        :network.start_link(
          sta: [
            ssid: ssid,
            psk: psk,
            connected: fn -> IO.puts("WiFi: connected") end,
            got_ip: fn _info -> send(me, :got_ip) end,
            disconnected: &on_wifi_disconnected/0
          ]
        )

      wait_ip()
    end
  end

  # network ドライバは切れても自分ではつなぎ直さないので、少し待ってつなぎ直す。
  # コールバックの中から network を呼ぶと詰まるかもしれないので、別プロセスで行う。
  defp on_wifi_disconnected do
    IO.puts("WiFi: disconnected, reconnecting in #{div(@wifi_retry_ms, 1000)} s")

    spawn(fn ->
      :timer.sleep(@wifi_retry_ms)
      :network.sta_connect()
    end)
  end

  defp wait_ip do
    IO.puts("WiFi: waiting for IP address...")

    receive do
      :got_ip -> :ok
    after
      @wifi_log_ms -> wait_ip()
    end
  end
end
