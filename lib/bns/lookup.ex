defmodule Bns.Lookup do
  @moduledoc """
  Forward lookup, reverse lookup and the list of names.

  Lookups run in the calling process, not in `Bns.Server` (design notes,
  section 7): the server only puts the session and settings into its ETS
  table, and callers do the Zenoh gets themselves.

  ## How the table of names is made

  Every lookup reads all `name` records (`bns/v1/name/*/*`) and the live ZIDs
  (`@/*/router`), then resolves them into one table:

  1. For each buid, only the record with the newest timestamp counts
     (decision 15). A BEAM that renamed itself on ZenohexPico cannot delete
     its old record; this makes the old name go away.
  2. A record counts only while its ZID is live (decision 11).
  3. For each name, the record with the oldest timestamp wins (decision 14).
     Equal timestamps go to the smaller buid.

  Reading all records instead of only `bns/v1/name/<blid>/*` is needed for
  step 1, and cheap at the scale bns aims at (tens of BEAMs, decision 3).
  The resolved table is cached for `cache_ttl` milliseconds (decision 22);
  `fresh: true` skips the cache (decision 20).

  This module must run on AtomVM; it uses only the `Enum`, `Map` and `MapSet`
  functions that AtomVM has, plus `:lists` and `:maps`.
  """

  alias Bns.{Liveness, Record, Zenoh}

  @type name_record :: %{blid: binary(), buid: binary(), zid: binary(), time: binary()}
  @type table :: %{by_blid: %{binary() => binary()}, by_buid: %{binary() => binary()}}

  @doc false
  @spec buid_of(binary(), keyword()) :: {:ok, binary()} | {:error, term()}
  def buid_of(blid, opts) do
    with {:ok, table} <- table(opts), do: fetch_entry(table.by_blid, blid)
  end

  @doc false
  @spec blid_of(binary(), keyword()) :: {:ok, binary()} | {:error, term()}
  def blid_of(buid, opts) do
    with {:ok, table} <- table(opts), do: fetch_entry(table.by_buid, buid)
  end

  @doc false
  @spec list(keyword()) :: {:ok, [{binary(), binary()}]} | {:error, term()}
  def list(opts) do
    with {:ok, table} <- table(opts), do: {:ok, :lists.sort(:maps.to_list(table.by_blid))}
  end

  defp fetch_entry(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, :not_found}
    end
  end

  @doc """
  The resolved table, from the cache unless it is stale or `fresh: true`.
  """
  @spec table(keyword()) :: {:ok, table()} | {:error, term()}
  def table(opts) do
    server = Keyword.get(opts, :server, Bns)

    with {:ok, config} <- config(server) do
      now = :erlang.monotonic_time(:millisecond)

      case cached(server, now, Keyword.get(opts, :fresh, false)) do
        {:ok, table} ->
          {:ok, table}

        :miss ->
          timeout = Keyword.get(opts, :timeout, config.timeout)

          with {:ok, records, live} <- fetch(config.impl, config.session, timeout) do
            table = resolve(records, live)
            :ets.insert(server, {:table, table, now + config.cache_ttl})
            {:ok, table}
          end
      end
    end
  end

  @doc false
  @spec config(atom()) :: {:ok, map()} | {:error, :not_started}
  def config(server) do
    case :ets.lookup(server, :config) do
      [{:config, config}] -> {:ok, config}
      [] -> {:error, :not_started}
    end
  catch
    # No such table: the server is not running.
    :error, _ -> {:error, :not_started}
  end

  defp cached(_server, _now, true), do: :miss

  defp cached(server, now, false) do
    case :ets.lookup(server, :table) do
      [{:table, table, expires}] when expires > now -> {:ok, table}
      _ -> :miss
    end
  catch
    :error, _ -> :miss
  end

  @doc false
  @spec invalidate(atom()) :: :ok
  def invalidate(server) do
    :ets.delete(server, :table)
    :ok
  end

  @doc """
  Reads all `name` records and the live ZIDs.
  """
  @spec fetch(Zenoh.impl(), Zenoh.session(), pos_integer()) ::
          {:ok, [name_record()], MapSet.t(binary())} | {:error, term()}
  def fetch(impl, session, timeout) do
    {:ok, selector} = Record.list_selector("name")

    with {:ok, samples} <- Zenoh.get(impl, session, selector, timeout),
         {:ok, live} <- Liveness.live_zids(impl, session, timeout) do
      {:ok, Enum.flat_map(samples, &to_record/1), live}
    end
  end

  defp to_record(%{key_expr: key, payload: payload, timestamp: ts}) when is_binary(ts) do
    with {:ok, {"name", blid, buid}} <- Record.parse_key(key),
         {:ok, %{zid: zid}} <- Record.decode_value(payload) do
      [%{blid: blid, buid: buid, zid: zid, time: Zenoh.timestamp_time(ts)}]
    else
      _ -> []
    end
  end

  defp to_record(_), do: []

  @doc """
  Resolves records into the table of names (see the module documentation).

      iex> live = MapSet.new(["z1", "z2"])
      iex> records = [
      ...>   %{blid: "a", buid: "b1", zid: "z1", time: "2026-01-01T00:00:01.000000000Z"},
      ...>   %{blid: "a", buid: "b2", zid: "z2", time: "2026-01-01T00:00:02.000000000Z"},
      ...>   %{blid: "c", buid: "b3", zid: "dead", time: "2026-01-01T00:00:00.000000000Z"}
      ...> ]
      iex> Bns.Lookup.resolve(records, live)
      %{by_blid: %{"a" => "b1"}, by_buid: %{"b1" => "a"}}
  """
  @spec resolve([name_record()], MapSet.t(binary())) :: table()
  def resolve(records, live) do
    newest_per_buid =
      Enum.reduce(records, %{}, fn r, acc ->
        case Map.fetch(acc, r.buid) do
          {:ok, old} when old.time >= r.time -> acc
          _ -> Map.put(acc, r.buid, r)
        end
      end)

    winners =
      newest_per_buid
      |> :maps.values()
      |> Enum.filter(&MapSet.member?(live, &1.zid))
      |> Enum.reduce(%{}, fn r, acc ->
        case Map.fetch(acc, r.blid) do
          {:ok, old} when {old.time, old.buid} <= {r.time, r.buid} -> acc
          _ -> Map.put(acc, r.blid, r)
        end
      end)
      |> :maps.values()

    %{
      by_blid: Enum.reduce(winners, %{}, &Map.put(&2, &1.blid, &1.buid)),
      by_buid: Enum.reduce(winners, %{}, &Map.put(&2, &1.buid, &1.blid))
    }
  end
end
