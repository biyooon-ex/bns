# Tests tagged :zenohd need a zenohd. It is started here and stops with this
# BEAM. Without zenohd installed, those tests are skipped.
case Bns.Test.Zenohd.start() do
  :ok ->
    ExUnit.start()

  {:error, reason} ->
    IO.puts("zenohd not available (#{inspect(reason)}); skipping tests tagged :zenohd")
    ExUnit.start(exclude: [:zenohd])
end
