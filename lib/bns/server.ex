defmodule Bns.Server do
  @moduledoc """
  Claims and keeps this BEAM's name (design notes, decisions 13 to 16).

  Started either by the application process that opened the Zenoh session,
  after opening it (decision 26), or as a supervisor child after the session
  owner, with `:session` (and `:zid`) given as `{M, F, A}` (decision 30). It owns an ETS table named after the server,
  holding the session and settings for `Bns.Lookup` and the lookup cache.

  ## Claiming a name

  Each check (right after start, then every `check_interval` once
  registered, every `retry_interval` otherwise) does:

  1. Read all `name` records and the live ZIDs (`Bns.Lookup.fetch/3`).
  2. If this session's ZID is not live, the status is `:disconnected`
     (decision 13: do not trust a successful open alone).
  3. If a record with this buid has a different live ZID, another BEAM runs
     with the same buid: `{:conflict, :duplicate_buid}`. Nothing is written.
  4. If this BEAM's record (same key, same ZID) is missing, probe: if another
     live buid holds the name, `{:conflict, {:name_taken, buid}}` and nothing
     is written. Otherwise put the record (this also restores it after a
     zenohd restart, decision 16), delete this buid's records under other
     names where the library can delete (decision 15), wait `settle`
     milliseconds, and read again.
  5. Resolve (`Bns.Lookup.resolve/2`): if this buid holds the name,
     `:registered`; otherwise `{:conflict, {:name_taken, buid}}` (decision 14:
     the older record wins).

  A conflict does not stop the server or the application. The losing BEAM
  keeps checking, and takes the name if the holder goes away.
  """

  use GenServer

  alias Bns.{Lookup, Record, Zenoh}

  @defaults [
    timeout: 1_000,
    cache_ttl: 30_000,
    check_interval: 60_000,
    retry_interval: 5_000,
    settle: 500
  ]
  # Written out because AtomVM has no Keyword.keys/1.
  @setting_keys [:timeout, :cache_ttl, :check_interval, :retry_interval, :settle]

  @type status ::
          :lookup_only
          | :connecting
          | :disconnected
          | :registered
          | {:conflict, {:name_taken, binary()} | :duplicate_buid}
          | {:error, term()}

  @doc false
  def start_link(opts) do
    name = Keyword.get(opts, :name, Bns)
    GenServer.start_link(__MODULE__, Keyword.put(opts, :name, name), name: name)
  end

  @impl true
  def init(opts) do
    with {:ok, session} <- fetch_opt(opts, :session),
         session = apply_mfa(session),
         impl = Keyword.get_lazy(opts, :zenoh, &Zenoh.default_impl/0),
         blid = Keyword.get(opts, :blid),
         :ok <- check_blid(blid),
         {:ok, buid} <- Bns.Buid.generate(opts),
         {:ok, zid} <- session_zid(opts, impl, session, blid) do
      name = Keyword.fetch!(opts, :name)
      settings = Keyword.merge(@defaults, Keyword.take(opts, @setting_keys))

      :ets.new(name, [:set, :public, :named_table])

      config = %{
        impl: impl,
        session: session,
        buid: buid,
        timeout: settings[:timeout],
        cache_ttl: settings[:cache_ttl]
      }

      :ets.insert(name, {:config, config})

      state = %{
        name: name,
        impl: impl,
        session: session,
        blid: blid,
        buid: buid,
        zid: zid,
        status: if(blid, do: :connecting, else: :lookup_only),
        timeout: settings[:timeout],
        check_interval: settings[:check_interval],
        retry_interval: settings[:retry_interval],
        settle: settings[:settle]
      }

      if blid, do: send(self(), :check)
      {:ok, state}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  defp fetch_opt(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, {:missing_option, key}}
    end
  end

  # `{M, F, A}` is applied here, in init, so that a restarted server picks up
  # the session (or ZID) of the restarted session owner (decision 30). The
  # return value is used as is. Sessions are references, so a 3-tuple of an
  # atom, an atom and a list is never a value.
  defp apply_mfa({m, f, a}) when is_atom(m) and is_atom(f) and is_list(a), do: apply(m, f, a)
  defp apply_mfa(value), do: value

  defp check_blid(nil), do: :ok
  defp check_blid(blid), do: if(Record.valid_name?(blid), do: :ok, else: {:error, :invalid_blid})

  # The ZID in router form. ZenohexPico cannot tell its ZID, so the
  # application must pass the :session_zid it used (decision 18); a lookup-only
  # server does not need one.
  defp session_zid(opts, impl, session, blid) do
    case Keyword.fetch(opts, :zid) do
      {:ok, zid} ->
        zid |> apply_mfa() |> normalize_zid()

      :error ->
        case Zenoh.zid(impl, session) do
          {:ok, zid} -> {:ok, zid}
          {:error, _} when blid == nil -> {:ok, nil}
          {:error, :unsupported} -> {:error, :zid_required}
          error -> error
        end
    end
  end

  defp normalize_zid(zid) when is_binary(zid) do
    case Bns.Zid.uuid_to_router_form(zid) do
      {:ok, router_form} -> {:ok, router_form}
      :error -> {:ok, zid}
    end
  end

  defp normalize_zid(_), do: {:error, :invalid_zid}

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  @impl true
  def handle_info(:check, state) do
    state = %{state | status: check(state)}

    interval =
      if state.status == :registered, do: state.check_interval, else: state.retry_interval

    :erlang.send_after(interval, self(), :check)
    {:noreply, state}
  end

  defp check(state) do
    with {:ok, records, live} <- fetch(state) do
      cond do
        not MapSet.member?(live, state.zid) -> :disconnected
        duplicate?(records, live, state) -> {:conflict, :duplicate_buid}
        own_record?(records, state) -> evaluate(records, live, state)
        true -> probe_and_claim(records, live, state)
      end
    end
  end

  defp fetch(state) do
    case Lookup.fetch(state.impl, state.session, state.timeout) do
      {:error, :no_router} -> :disconnected
      {:error, reason} -> {:error, reason}
      ok -> ok
    end
  end

  defp duplicate?(records, live, state) do
    Enum.any?(records, fn r ->
      r.buid == state.buid and r.zid != state.zid and MapSet.member?(live, r.zid)
    end)
  end

  defp own_record?(records, state) do
    Enum.any?(records, fn r ->
      r.buid == state.buid and r.blid == state.blid and r.zid == state.zid
    end)
  end

  defp probe_and_claim(records, live, state) do
    case holder(records, live, state) do
      holder when holder != nil and holder != state.buid ->
        {:conflict, {:name_taken, holder}}

      _ ->
        with :ok <- claim(records, state) do
          Process.sleep(state.settle)

          with {:ok, records, live} <- fetch(state), do: evaluate(records, live, state)
        end
    end
  end

  defp claim(records, state) do
    {:ok, key} = Record.key("name", state.blid, state.buid)
    payload = Record.encode_value(%{zid: state.zid})

    with :ok <- Zenoh.put(state.impl, state.session, key, payload) do
      # Old names of this buid (decision 15). ZenohexPico cannot delete; the
      # newer timestamp then makes them ineffective.
      Enum.each(records, fn r ->
        if r.buid == state.buid and r.blid != state.blid do
          {:ok, old_key} = Record.key("name", r.blid, r.buid)
          Zenoh.delete(state.impl, state.session, old_key)
        end
      end)

      Lookup.invalidate(state.name)
      :ok
    end
  end

  defp evaluate(records, live, state) do
    case holder(records, live, state) do
      buid when buid == state.buid -> :registered
      nil -> :connecting
      other -> {:conflict, {:name_taken, other}}
    end
  end

  defp holder(records, live, state) do
    Map.get(Lookup.resolve(records, live).by_blid, state.blid)
  end
end
