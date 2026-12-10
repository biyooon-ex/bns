defmodule NervesBnsCheck do
  @moduledoc """
  Checks bns on Nerves (BeagleBone Green) with Zenohex.

  On boot, `NervesBnsCheck.Node` connects to the zenohd on the Mac, claims the
  name in `:blid` and logs the status and the name list every 10 s. Read the log
  with `RingLogger.attach` (or `RingLogger.next`) over ssh, or call `report/0`.
  """

  @doc "Prints what bns sees now (uses no cache)."
  def report do
    IO.puts("status: #{inspect(Bns.status())}")
    IO.puts("self_buid: #{inspect(Bns.self_buid())}")
    IO.puts("list: #{inspect(Bns.list(fresh: true))}")
  end

  @doc "Prints the values that the buid is made from."
  def seed do
    IO.puts("atomvm?: #{Bns.Platform.atomvm?()}")
    IO.puts("default zenoh: #{inspect(Bns.Zenoh.default_impl())}")
    IO.puts("Nerves.Runtime.serial_number: #{inspect(Nerves.Runtime.serial_number())}")
    IO.puts("device_seed: #{inspect(Bns.Buid.device_seed())}")
  end
end
