defmodule Bns.MixProject do
  use Mix.Project

  def project do
    [
      app: :bns,
      version: "0.2.2",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      description: "Biyooon Name System: human-readable names for BEAMs over Zenoh",
      package: package(),
      docs: docs()
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => "https://github.com/biyooon-ex/bns"}
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "CHANGELOG.md"]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :crypto]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # The application chooses one (design notes, decision 19): Zenohex on the
      # BEAM (Mac, Linux, Nerves), ZenohexPico on AtomVM.
      {:zenohex, "~> 0.9", optional: true},
      # Same version as the AtomVM firmware (experiments/atomvm_patched_fw).
      {:zenohex_pico, "== 0.1.0-alpha.5", optional: true},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end
end
