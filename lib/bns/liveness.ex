defmodule Bns.Liveness do
  @moduledoc """
  Which Zenoh sessions are alive (design notes, decision 11, option C).

  A get on `@/*/router` reaches every router. Each router answers with one
  JSON document listing the sessions connected to it (design notes 2.3):

      {"zid":"<router>", "sessions":[{"peer":"<ZID>","whatami":"client",...}], ...}

  A session is alive if its ZID is in the `sessions` of any router. ZIDs here
  are in router form (see `Bns.Zid`), the same form bns writes into records.
  """

  @selector "@/*/router"
  # A router always answers, so an empty answer is retried a little
  # (design notes, decision 34). Measured on Zenohex 0.10.2, this get never
  # came back empty, but it costs nothing when it does not.
  @empty_retries 2
  @empty_retry_ms 5

  @doc """
  Returns the set of ZIDs connected to any router.

  `{:error, :no_router}` means that no router answered, so nothing can be
  said about liveness (as opposed to an empty set). An empty answer is tried
  again twice, 5 ms apart, before giving this.
  """
  @spec live_zids(Bns.Zenoh.impl(), Bns.Zenoh.session(), pos_integer()) ::
          {:ok, MapSet.t(binary())} | {:error, term()}
  def live_zids(impl, session, timeout) do
    get = fn -> Bns.Zenoh.get(impl, session, @selector, timeout) end

    case retry_empty(get, @empty_retries, @empty_retry_ms) do
      {:ok, []} ->
        {:error, :no_router}

      {:ok, replies} ->
        zids =
          replies
          |> Enum.flat_map(fn %{payload: payload} ->
            case parse_router_reply(payload) do
              {:ok, zids} -> zids
              :error -> []
            end
          end)
          |> MapSet.new()

        {:ok, zids}

      error ->
        error
    end
  end

  @doc false
  # Calls `get` again, up to `retries` more times `wait_ms` apart, while it
  # gives {:ok, []}.
  @spec retry_empty((-> term()), non_neg_integer(), non_neg_integer()) :: term()
  def retry_empty(get, retries, wait_ms) do
    case get.() do
      {:ok, []} when retries > 0 ->
        Process.sleep(wait_ms)
        retry_empty(get, retries - 1, wait_ms)

      result ->
        result
    end
  end

  @doc """
  Reads the session ZIDs out of one router's admin-space document.

      iex> Bns.Liveness.parse_router_reply(~s({"zid":"r1","sessions":[{"peer":"a1","whatami":"client"},{"peer":"r2","whatami":"router"}]}))
      {:ok, ["a1", "r2"]}
      iex> Bns.Liveness.parse_router_reply("oops")
      :error
  """
  @spec parse_router_reply(binary()) :: {:ok, [binary()]} | :error
  def parse_router_reply(payload) do
    case JSON.decode(payload) do
      {:ok, %{"sessions" => sessions}} when is_list(sessions) ->
        {:ok, for(%{"peer" => zid} when is_binary(zid) <- sessions, do: zid)}

      _ ->
        :error
    end
  end
end
