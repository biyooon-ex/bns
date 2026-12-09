defmodule Esp32ZidCheck.MixProject do
  use Mix.Project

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
        flash: [
          "atomvm.packbeam",
          "atomvm.esp32.flash --port /dev/cu.usbmodem2101 --baud 921600"
        ]
      ]
    ]
  end

  def application do
    []
  end

  # zenohex_coreS3_check と同じ組み合わせ（CoreS3 に書き込んだ
  # zenohex_pico v0.1.0-alpha.3 の AtomVM に合わせている）
  defp deps do
    [
      {:exatomvm, github: "atomvm/exatomvm", runtime: false},
      {:atomvm, "~> 0.7.0-beta.0", optional: true, runtime: false},
      {:pythonx, "~> 0.4.0", runtime: false},
      {:zenohex_pico, "== 0.1.0-alpha.3"}
    ]
  end
end
