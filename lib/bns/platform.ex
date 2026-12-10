defmodule Bns.Platform do
  @moduledoc false

  # True when running on AtomVM. `:erlang.system_info(:machine)` returns
  # ~c"ATOM" on AtomVM and ~c"BEAM" on the BEAM (design notes, decision 19).
  @spec atomvm?() :: boolean()
  def atomvm?, do: :erlang.system_info(:machine) == ~c"ATOM"
end
