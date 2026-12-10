defmodule Bns.Zenoh do
  @moduledoc """
  A thin layer over Zenohex and ZenohexPico (design notes, decision 19).

  This module is a public API (decision 31). Applications that run on both
  the BEAM (Zenohex) and AtomVM (ZenohexPico) may use it instead of writing
  the same layer themselves. bns keeps what is written here compatible.

  It works on a session that the application opened (decision 17):

  | | Zenohex | ZenohexPico |
  | --- | --- | --- |
  | `put/4` | `Session.put/4` | `Session.put/4` |
  | `get/4` | `Session.get/4` | `Session.get/4` |
  | `delete/3` | `Session.delete/3` | not available: `{:error, :unsupported}` |
  | `zid/2` | `Session.info/1` | not available: `{:error, :unsupported}` |
  | `watch/5` | subscriber | polling with get |

  The first argument, `impl`, is the library module: `Zenohex` or
  `ZenohexPico`. `default_impl/0` picks ZenohexPico on AtomVM and Zenohex on
  the BEAM. `timestamp_time/1` takes the time out of a Zenoh timestamp.

  What is guaranteed:

  - `get/4` gives `{:ok, samples}`, where each sample is a plain map
    `%{key_expr: binary, payload: binary, timestamp: binary | nil}`, so the
    caller does not depend on either library's structs. Only `:put` replies
    are kept; replies that are errors or deletions are dropped.
  - A query that nobody answers gives `{:ok, []}` on both libraries.
  - `delete/3` and `zid/2` give `{:error, :unsupported}` on ZenohexPico,
    until ZenohexPico has them.
  - `zid/2` gives the ZID in router form (see `Bns.Zid`).
  - `watch/5` tells the same messages on both libraries; see its
    documentation.
  """

  # The application brings one of the two libraries, not both.
  @compile {:no_warn_undefined, [Zenohex.Session, ZenohexPico.Session]}

  @type impl :: Zenohex | ZenohexPico
  @type session :: term()
  @type sample :: %{key_expr: binary(), payload: binary(), timestamp: binary() | nil}

  @doc "ZenohexPico on AtomVM, Zenohex on the BEAM."
  @spec default_impl() :: impl()
  def default_impl, do: if(Bns.Platform.atomvm?(), do: ZenohexPico, else: Zenohex)

  @doc "Puts `payload` under `key`."
  @spec put(impl(), session(), binary(), binary()) :: :ok | {:error, term()}
  def put(Zenohex, session, key, payload), do: Zenohex.Session.put(session, key, payload)
  def put(ZenohexPico, session, key, payload), do: ZenohexPico.Session.put(session, key, payload)

  @doc """
  Gets the values under `selector`, waiting at most `timeout` milliseconds.
  Gives `{:ok, []}` when nobody answers.
  """
  @spec get(impl(), session(), binary(), pos_integer()) :: {:ok, [sample()]} | {:error, term()}
  def get(Zenohex, session, selector, timeout),
    do: session |> Zenohex.Session.get(selector, timeout) |> normalize_get()

  def get(ZenohexPico, session, selector, timeout) do
    case ZenohexPico.Session.get(session, selector, timeout) do
      # ZenohexPico alpha.5 reports a query with no replies as {:error, :timeout},
      # returned at once, not after the timeout (design notes 7.4).
      {:error, :timeout} -> {:ok, []}
      result -> normalize_get(result)
    end
  end

  @doc "Deletes `key`. `{:error, :unsupported}` on ZenohexPico."
  @spec delete(impl(), session(), binary()) :: :ok | {:error, term()}
  def delete(Zenohex, session, key), do: Zenohex.Session.delete(session, key)
  def delete(ZenohexPico, _session, _key), do: {:error, :unsupported}

  @doc """
  The ZID of the session, in router form (see `Bns.Zid`).
  `{:error, :unsupported}` on ZenohexPico.
  """
  @spec zid(impl(), session()) :: {:ok, binary()} | {:error, term()}
  def zid(Zenohex, session) do
    case Zenohex.Session.info(session) do
      {:ok, %{zid: zid}} when is_binary(zid) -> {:ok, zid}
      {:ok, other} -> {:error, {:unexpected_info, other}}
      error -> error
    end
  end

  def zid(ZenohexPico, _session), do: {:error, :unsupported}

  @doc """
  Watches the values under `key_expr` and tells `pid` about them (decision 32).

  `pid` gets the current values once, then each newer value, as

      {:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}

  The same value (key and timestamp) is not told twice. Values in between may
  be skipped. Deletions are not told. The watch stops on `unwatch/1` or when
  `pid` exits.

  On Zenohex a subscriber does the work and the options are ignored. On
  ZenohexPico, which has no subscriber, a process polls with get:

  - `:poll_interval_ms` (1000) — from the end of one get to the start of the
    next. Change it later with `set_poll_interval/2`.
  - `:poll_get_timeout_ms` (500) — timeout of each get. On AtomVM it also
    bounds how long a get blocks a scheduler thread when zenohd is out of
    reach.

  On ESP32, polling needs the AtomVM firmware with the patched zenoh-pico
  (design notes, decision 25); without it the router drops the session about
  10 s after each get.
  """
  @spec watch(impl(), session(), binary(), pid(), keyword()) ::
          {:ok, Bns.Zenoh.Watch.ref()} | {:error, term()}
  def watch(impl, session, key_expr, pid, opts \\ []),
    do: Bns.Zenoh.Watch.start(impl, session, key_expr, pid, opts)

  @doc "Stops a watch. `:ok` also if it has already stopped."
  @spec unwatch(Bns.Zenoh.Watch.ref()) :: :ok
  def unwatch(ref), do: Bns.Zenoh.Watch.stop(ref)

  @doc """
  Changes the polling interval of a ZenohexPico watch, from the next round.
  Does nothing on Zenohex and gives `:ok`. `{:error, :not_found}` if the
  watch has stopped.
  """
  @spec set_poll_interval(Bns.Zenoh.Watch.ref(), pos_integer()) :: :ok | {:error, term()}
  def set_poll_interval(ref, ms), do: Bns.Zenoh.Watch.set_poll_interval(ref, ms)

  @doc """
  The time part of a Zenoh timestamp `"<RFC 3339>/<ZID>"`.

  Both libraries write the time with 9 fractional digits in UTC (`Z`), so
  these strings compare in time order (design notes, decision 14). The ZID
  part is written differently by the two libraries and is not used.

      iex> Bns.Zenoh.timestamp_time("2026-12-10T06:28:41.500549999Z/60d44830c110eea4e0c8a06a5b6803d6")
      "2026-12-10T06:28:41.500549999Z"
  """
  @spec timestamp_time(binary()) :: binary()
  def timestamp_time(timestamp) when is_binary(timestamp),
    do: timestamp |> :binary.split("/") |> hd()

  # Zenohex 0.10.2 reports a query with no replies as this error, not as
  # {:ok, []}: "native/zenohex_nif/src/session.rs:405: channel is empty and closed".
  @no_replies "channel is empty and closed"

  defp normalize_get({:ok, replies}), do: {:ok, Enum.flat_map(replies, &to_samples/1)}

  defp normalize_get({:error, reason} = error) when is_binary(reason) do
    if :binary.match(reason, @no_replies) == :nomatch, do: error, else: {:ok, []}
  end

  defp normalize_get(error), do: error

  # A reply or a subscriber's sample of either library as [sample()], or []
  # for errors and deletions.
  @doc false
  def to_samples(%{kind: :put, key_expr: key, payload: payload} = s)
      when is_binary(key) and is_binary(payload),
      do: [%{key_expr: key, payload: payload, timestamp: Map.get(s, :timestamp)}]

  def to_samples(_), do: []
end
