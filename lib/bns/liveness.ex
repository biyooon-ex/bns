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

  @doc """
  Returns the set of ZIDs connected to any router.

  `{:error, :no_router}` means that no router answered, so nothing can be
  said about liveness (as opposed to an empty set).
  """
  @spec live_zids(Bns.Zenoh.impl(), Bns.Zenoh.session(), pos_integer()) ::
          {:ok, MapSet.t(binary())} | {:error, term()}
  def live_zids(impl, session, timeout) do
    case Bns.Zenoh.get(impl, session, @selector, timeout) do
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
