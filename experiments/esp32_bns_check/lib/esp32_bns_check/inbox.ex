defmodule Esp32BnsCheck.Inbox do
  @moduledoc """
  `Bns.Zenoh.watch/5` の確認（bns の決定 32）。`bns/check/inbox/**` を watch し、
  届いた値をシリアルに出す（前の通知からの経過時間付き）。

  Mac の `mac_feed.exs` が書く次のキーは、命令としても扱う。

  - `bns/check/inbox/interval` — payload の整数（ms）を `set_poll_interval/2` に渡す。
  - `bns/check/inbox/kill` — `Esp32BnsCheck.ZenohSession` を kill する
    （`one_for_all` で部分木ごと起動し直すことの確認。bns の決定 30）。

  起動した時点ですでにある値は、watch が最初に一度知らせてくるが、命令としては
  扱わない（起動し直すたびに kill されないように）。そのため、watch の前に get で
  今の値のタイムスタンプを覚えておく。
  """

  use GenServer

  alias Esp32BnsCheck.ZenohSession

  @key_expr "bns/check/inbox/**"
  @interval_key "bns/check/inbox/interval"
  @kill_key "bns/check/inbox/kill"

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  def child_spec(opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [opts]},
      type: :worker,
      restart: :permanent
    }
  end

  @impl true
  def init(opts) do
    session = ZenohSession.session()
    poll_ms = Keyword.get(opts, :poll_interval_ms, 1_000)

    stale =
      case Bns.Zenoh.get(ZenohexPico, session, @key_expr, 500) do
        {:ok, samples} ->
          Enum.reduce(samples, %{}, fn s, acc -> Map.put(acc, s.key_expr, s.timestamp) end)

        error ->
          IO.puts("[inbox] get failed: #{inspect(error)}")
          %{}
      end

    started = now()

    case Bns.Zenoh.watch(ZenohexPico, session, @key_expr, self(), poll_interval_ms: poll_ms) do
      {:ok, ref} ->
        IO.puts("[inbox] watching #{@key_expr} every #{poll_ms} ms (#{now() - started} ms)")
        {:ok, %{ref: ref, stale: stale, last: now()}}

      error ->
        IO.puts("[inbox] watch failed: #{inspect(error)}")
        {:stop, error}
    end
  end

  @impl true
  def handle_info({:zenoh_watch, ref, sample}, %{ref: ref} = state) do
    %{key_expr: key, payload: payload, timestamp: t} = sample
    t_now = now()
    old? = Map.get(state.stale, key) == t
    mark = if old?, do: " (already there)", else: ""
    IO.puts("[inbox] #{key} = #{inspect(payload)} (+#{t_now - state.last} ms)#{mark}")
    unless old?, do: command(key, payload, ref)
    {:noreply, %{state | last: t_now}}
  end

  def handle_info(other, state) do
    IO.puts("[inbox] unexpected: #{inspect(other)}")
    {:noreply, state}
  end

  defp command(@interval_key, payload, ref) do
    ms = :erlang.binary_to_integer(payload)
    IO.puts("[inbox] set_poll_interval #{ms}: #{inspect(Bns.Zenoh.set_poll_interval(ref, ms))}")
  end

  defp command(@kill_key, _payload, _ref) do
    IO.puts("[inbox] killing the session holder")
    :erlang.exit(:erlang.whereis(ZenohSession), :kill)
  end

  defp command(_key, _payload, _ref), do: :ok

  defp now, do: :erlang.monotonic_time(:millisecond)
end
