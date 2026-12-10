defmodule Esp32BnsCheck.ZenohSession do
  @moduledoc """
  Zenoh のセッションを開いて持つプロセス（アプリ側のコードの例。bns の決定 30）。

  `one_for_all` の Supervisor の先頭に置き、bns と `Esp32BnsCheck.Inbox` には
  `session/0` と `zid/0` を `{M, F, A}` で渡す。このプロセスが落ちると部分木ごと
  起動し直され、新しい ZID で開き直したセッションを bns も watch も使う。
  """

  use GenServer

  alias Esp32BnsCheck.Net

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def child_spec(arg) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [arg]}, type: :worker, restart: :permanent}
  end

  def session, do: GenServer.call(__MODULE__, :session)
  def zid, do: GenServer.call(__MODULE__, :zid)

  @impl true
  def init(_) do
    zid = Bns.Zid.new()
    session = open(zid)
    IO.puts("[session] opened, zid #{zid}")
    {:ok, %{session: session, zid: zid}}
  end

  @impl true
  def handle_call(:session, _from, state), do: {:reply, state.session, state}
  def handle_call(:zid, _from, state), do: {:reply, state.zid, state}

  defp open(zid) do
    case Net.open(zid) do
      {:ok, session} ->
        session

      error ->
        IO.puts("[session] open failed: #{inspect(error)}; retry in 1 s")
        :timer.sleep(1_000)
        open(zid)
    end
  end
end
