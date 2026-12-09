defmodule Esp32ZidCheck.MixProject do
  use Mix.Project

  @flash_steps [
    "compile --force",
    "atomvm.packbeam",
    "atomvm.esp32.flash --port /dev/cu.usbmodem2101 --baud 921600"
  ]

  def project do
    [
      app: :esp32_zid_check,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      atomvm: [
        start: Esp32ZidCheck
      ],
      aliases: [
        # 確認 1〜7
        flash: [(&mode("full", &1)) | @flash_steps],
        # get しないモード（lib/esp32_zid_check.ex の moduledoc）
        flash_idle: [(&mode("idle", &1)) | @flash_steps]
      ]
    ]
  end

  # モードはコンパイル時の環境変数で決まるので、切り替えたら必ずコンパイルし直す
  defp mode(mode, _args), do: System.put_env("ZID_CHECK_MODE", mode)

  def application do
    []
  end

  # zenohex_pico は CoreS3 に書き込んだ AtomVM（リリース ZIP）と同じ版にする。
  # 設計メモ 2.3 の 1〜3 回目は v0.1.0-alpha.3、5 回目以降は v0.1.0-alpha.5
  defp deps do
    [
      {:exatomvm, github: "atomvm/exatomvm", runtime: false},
      {:atomvm, "~> 0.7.0-beta.0", optional: true, runtime: false},
      {:pythonx, "~> 0.4.0", runtime: false},
      {:zenohex_pico, "== 0.1.0-alpha.5"}
    ]
  end
end
