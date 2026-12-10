defmodule Esp32BnsCheck.MixProject do
  use Mix.Project

  def project do
    [
      app: :esp32_bns_check,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      atomvm: [start: Esp32BnsCheck],
      aliases: [
        flash: [
          "compile --force",
          "atomvm.packbeam",
          "atomvm.esp32.flash --port /dev/cu.usbmodem2101 --baud 921600"
        ]
      ]
    ]
  end

  def application, do: []

  # zenohex_pico は CoreS3 に書き込んだ AtomVM（experiments/atomvm_patched_fw）と
  # 同じ版にする。bns はこのリポジトリのものをそのまま使う。
  defp deps do
    [
      {:exatomvm, github: "atomvm/exatomvm", runtime: false},
      {:atomvm, "~> 0.7.0-beta.0", optional: true, runtime: false},
      {:pythonx, "~> 0.4.0", runtime: false},
      {:zenohex_pico, "== 0.1.0-alpha.5"},
      {:bns, path: "../.."}
    ]
  end
end
