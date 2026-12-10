defmodule Bns.Zenoh.Watch do
  @moduledoc """
  The processes behind `Bns.Zenoh.watch/5` (design notes, decision 32).

  One process per watch. It tells `pid` the current values under the key
  expression once, then each newer value, as

      {:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}

  where `ref` is what `Bns.Zenoh.watch/5` returned.

  - Zenohex: declares a subscriber first and then gets, so that no put in
    between is missed. Samples arrive from the subscriber and are passed on.
  - ZenohexPico: gets every `poll_interval_ms`, counted from the end of the
    previous get.

  Either way, a value is passed on only if it is newer than the last one
  passed on for the same key: same timestamp means the same value (seen both
  by the get and by the subscriber); an older timestamp is dropped. Values
  without a timestamp are compared by payload. Deletions are not passed on.

  The process stops on `Bns.Zenoh.unwatch/1` or when `pid` exits.
  """

  use GenServer

  alias Bns.Zenoh

  # The application brings one of the two libraries, not both.
  @compile {:no_warn_undefined, [Zenohex.Session, Zenohex.Subscriber]}

  @default_poll_interval_ms 1_000
  @default_poll_get_timeout_ms 500
  # Timeout of the first get on Zenohex, which ignores the poll options.
  @zenohex_get_timeout_ms 1_000

  @opaque ref :: pid()

  @doc false
  @spec start(Zenoh.impl(), Zenoh.session(), binary(), pid(), keyword()) ::
          {:ok, ref()} | {:error, term()}
  def start(impl, session, key_expr, pid, opts) do
    with :ok <- check_opts(opts) do
      GenServer.start(__MODULE__, {impl, session, key_expr, pid, opts})
    end
  end

  @doc false
  @spec stop(ref()) :: :ok
  def stop(ref) do
    GenServer.call(ref, :stop)
  catch
    :exit, _ -> :ok
  end

  @doc false
  @spec set_poll_interval(ref(), pos_integer()) :: :ok | {:error, term()}
  def set_poll_interval(ref, ms) when is_integer(ms) and ms > 0 do
    GenServer.call(ref, {:set_poll_interval, ms})
  catch
    :exit, _ -> {:error, :not_found}
  end

  def set_poll_interval(_ref, _ms), do: {:error, :invalid_poll_interval}

  defp check_opts(opts) do
    cond do
      not pos_integer?(Keyword.get(opts, :poll_interval_ms, 1)) ->
        {:error, :invalid_poll_interval}

      not pos_integer?(Keyword.get(opts, :poll_get_timeout_ms, 1)) ->
        {:error, :invalid_poll_get_timeout}

      true ->
        :ok
    end
  end

  defp pos_integer?(n), do: is_integer(n) and n > 0

  @impl true
  def init({impl, session, key_expr, pid, opts}) do
    :erlang.monitor(:process, pid)

    state = %{
      impl: impl,
      session: session,
      key_expr: key_expr,
      pid: pid,
      seen: %{},
      subscriber: nil,
      poll_interval_ms: Keyword.get(opts, :poll_interval_ms, @default_poll_interval_ms),
      poll_get_timeout_ms: Keyword.get(opts, :poll_get_timeout_ms, @default_poll_get_timeout_ms)
    }

    init_impl(impl, state)
  end

  defp init_impl(Zenohex, state) do
    # Subscribe before the get: a put between the two is then seen by the
    # subscriber, and one seen by both is dropped as already passed on.
    with {:ok, subscriber} <-
           Zenohex.Session.declare_subscriber(state.session, state.key_expr, self()),
         state = %{state | subscriber: subscriber},
         {:ok, samples} <-
           Zenoh.get(Zenohex, state.session, state.key_expr, @zenohex_get_timeout_ms) do
      {:ok, pass_on(samples, state)}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  defp init_impl(ZenohexPico, state) do
    case Zenoh.get(ZenohexPico, state.session, state.key_expr, state.poll_get_timeout_ms) do
      {:ok, samples} ->
        schedule_poll(state)
        {:ok, pass_on(samples, state)}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  defp init_impl(impl, _state), do: {:stop, {:unknown_impl, impl}}

  @impl true
  def handle_call(:stop, _from, state), do: {:stop, :normal, :ok, state}

  def handle_call({:set_poll_interval, ms}, _from, state),
    do: {:reply, :ok, %{state | poll_interval_ms: ms}}

  @impl true
  def handle_info(:poll, state) do
    # A failed get (zenohd out of reach, for example) is retried next round.
    state =
      case Zenoh.get(ZenohexPico, state.session, state.key_expr, state.poll_get_timeout_ms) do
        {:ok, samples} -> pass_on(samples, state)
        {:error, _} -> state
      end

    schedule_poll(state)
    {:noreply, state}
  end

  def handle_info({:DOWN, _mref, :process, pid, _reason}, %{pid: pid} = state),
    do: {:stop, :normal, state}

  # A sample from the Zenohex subscriber. Deletions give [].
  def handle_info(%{__struct__: Zenohex.Sample} = sample, state),
    do: {:noreply, pass_on(Zenoh.to_samples(sample), state)}

  def handle_info(_other, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{subscriber: subscriber}) when subscriber != nil do
    Zenohex.Subscriber.undeclare(subscriber)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  defp schedule_poll(state), do: :erlang.send_after(state.poll_interval_ms, self(), :poll)

  defp pass_on(samples, state) do
    seen =
      Enum.reduce(samples, state.seen, fn sample, seen ->
        last = Map.get(seen, sample.key_expr)

        if newer?(sample, last) do
          send(state.pid, {:zenoh_watch, self(), sample})
          Map.put(seen, sample.key_expr, sample)
        else
          seen
        end
      end)

    %{state | seen: seen}
  end

  @doc false
  # True if `sample` should be passed on, `last` being the last one passed on
  # for the same key (nil if none).
  def newer?(_sample, nil), do: true

  def newer?(%{timestamp: t}, %{timestamp: last_t}) when is_binary(t) and is_binary(last_t) do
    time = Zenoh.timestamp_time(t)
    last_time = Zenoh.timestamp_time(last_t)
    time > last_time or (time == last_time and t != last_t)
  end

  def newer?(sample, last), do: sample.payload != last.payload
end
