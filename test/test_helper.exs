# Tests tagged :zenohd need a zenohd. It is started here and stops with this
# BEAM. Without zenohd installed, those tests are skipped, unless
# BNS_REQUIRE_ZENOHD is set (CI), in which case the run fails.
case Bns.Test.Zenohd.start() do
  :ok ->
    ExUnit.start()

  {:error, reason} ->
    if System.get_env("BNS_REQUIRE_ZENOHD") in ["1", "true"] do
      raise "zenohd is required (BNS_REQUIRE_ZENOHD) but #{inspect(reason)}"
    end

    IO.puts("zenohd not available (#{inspect(reason)}); skipping tests tagged :zenohd")
    ExUnit.start(exclude: [:zenohd])
end
