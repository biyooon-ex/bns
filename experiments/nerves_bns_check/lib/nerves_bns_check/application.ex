defmodule NervesBnsCheck.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = target_children()
    opts = [strategy: :one_for_one, name: NervesBnsCheck.Supervisor]
    Supervisor.start_link(children, opts)
  end

  if Mix.target() == :host do
    defp target_children, do: []
  else
    defp target_children do
      [{NervesBnsCheck.Node, Application.get_all_env(:nerves_bns_check)}]
    end
  end
end
