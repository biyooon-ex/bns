defmodule NervesBnsCheck.Node do
  @moduledoc """
  Opens a Zenohex session to the router, starts bns on it and logs a report
  every 10 s. The session is opened by this process, which then calls
  `Bns.start_link/1` (design notes, decisions 17 and 26).
  """

  use GenServer
  require Logger

  @report_interval 10_000
  @retry_interval 2_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    state = %{
      router: Keyword.fetch!(opts, :router),
      blid: Keyword.fetch!(opts, :blid),
      session: nil,
      t0: System.monotonic_time(:millisecond)
    }

    Logger.info("[bns check] atomvm?: #{Bns.Platform.atomvm?()}")
    Logger.info("[bns check] default zenoh: #{inspect(Bns.Zenoh.default_impl())}")
    Logger.info("[bns check] serial_number: #{inspect(Nerves.Runtime.serial_number())}")
    Logger.info("[bns check] device_seed: #{inspect(Bns.Buid.device_seed())}")
    send(self(), :open)
    {:ok, state}
  end

  @impl true
  def handle_info(:open, state) do
    config =
      ~s({mode: "client", connect: {endpoints: ["#{state.router}"]}, scouting: {multicast: {enabled: false}}})

    case Zenohex.Session.open(config) do
      {:ok, session} ->
        {:ok, _pid} = Bns.start_link(session: session, blid: state.blid)
        {:ok, buid} = Bns.self_buid()
        {:ok, zid} = Bns.Zenoh.zid(Zenohex, session)

        Logger.info(
          "[bns check] started: blid #{state.blid}, buid #{buid}, zid #{zid} (router #{state.router})"
        )

        Process.send_after(self(), :report, @report_interval)
        {:noreply, %{state | session: session}}

      {:error, reason} ->
        Logger.warning("[bns check] session open failed: #{inspect(reason)}; retrying")
        Process.send_after(self(), :open, @retry_interval)
        {:noreply, state}
    end
  end

  def handle_info(:report, state) do
    t = div(System.monotonic_time(:millisecond) - state.t0, 1000)
    t1 = System.monotonic_time(:millisecond)
    list = Bns.list(fresh: true)
    ms = System.monotonic_time(:millisecond) - t1

    Logger.info(
      "[bns check] #{t} s: status #{inspect(Bns.status())}, list (#{ms} ms) #{inspect(list)}"
    )

    Process.send_after(self(), :report, @report_interval)
    {:noreply, state}
  end
end
