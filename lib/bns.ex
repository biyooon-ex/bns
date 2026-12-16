defmodule Bns do
  @moduledoc """
  Biyooon Name System: gives BEAMs human-readable names (blids) over Zenoh,
  in the manner of mDNS / DNS-SD.

  Each BEAM has a buid, a UUID fixed to the device (`Bns.Buid`), and may
  claim a blid, a name of `[a-zA-Z0-9_-]`, 1 to 63 characters, that does
  not have the form of a UUID (`uuid?/1`). Other BEAMs on the same Zenoh
  network look names up with `buid_of/2`, `blid_of/2` and
  `list/1`.

  ## Starting

  bns does not open a Zenoh session. The application opens one and then
  starts bns from the same process (design notes, decisions 17 and 26):

      {:ok, session} = Zenohex.Session.open(config)
      {:ok, _pid} = Bns.start_link(session: session, blid: "esp32a")

  On ZenohexPico (AtomVM), pass the ZID the session was opened with, since
  ZenohexPico cannot tell it (decision 18). `Bns.Zid.new/0` makes one:

      zid = Bns.Zid.new()
      {:ok, config} = ZenohexPico.Config.default()
      {:ok, config} = ZenohexPico.Config.insert(config, :session_zid, zid)
      {:ok, session} = ZenohexPico.Session.open(config)
      {:ok, _pid} = Bns.start_link(session: session, zid: zid, blid: "esp32a")

  ### As a supervisor child

  When a process of the application opens and holds the session, start bns
  after it under a `one_for_all` supervisor, and give `:session` (and
  `:zid`) as `{M, F, A}`. bns calls it when it starts, so after a restart it
  gets the new session (decision 30). AtomVM's `supervisor` has no
  `rest_for_one`, hence `one_for_all`.

      children = [
        MyApp.ZenohSession,
        {Bns,
         session: {MyApp.ZenohSession, :session, []},
         zid: {MyApp.ZenohSession, :zid, []},
         blid: "esp32a"}
      ]

      Supervisor.start_link(children, strategy: :one_for_all)

  Options of `start_link/1`:

  - `:session` (required) — the Zenoh session, or `{M, F, A}` that returns
    it.
  - `:blid` — the name to claim. Without it, bns only looks names up.
  - `:zid` — the session's ZID, as a UUID or in router form, or `{M, F, A}`
    that returns it. Required on ZenohexPico when `:blid` is given.
  - `:zenoh` — `Zenohex` or `ZenohexPico`. Default: ZenohexPico on AtomVM,
    Zenohex on the BEAM.
  - `:buid`, `:instance`, `:device_seed` — see `Bns.Buid.generate/1`.
  - `:name` — the registered name of the server and its ETS table. Default
    `Bns`. Pass the same atom as `:server` to the lookup functions.
  - `:timeout` (1000), `:cache_ttl` (30000), `:check_interval` (60000),
    `:retry_interval` (5000), `:settle` (500) — in milliseconds.

  ## Lookups

  Lookups run in the calling process and take these options:

  - `:fresh` — skip the cache. Use it when the BEAM found by a lookup did
    not answer.
  - `:timeout` — for each Zenoh get.
  - `:server` — the `:name` given to `start_link/1`. Default `Bns`.

  `{:error, :not_found}` means that no live BEAM holds the name.
  `{:error, :no_router}` means that no router answered (tried three times,
  decision 34), so nothing can be said; it is not "not found".
  """

  @doc "Starts bns on a session the caller has opened. See the module documentation."
  @spec start_link(keyword()) :: GenServer.on_start()
  defdelegate start_link(opts), to: Bns.Server

  @doc """
  The child specification for `{Bns, opts}`. The id is the `:name` option
  (default `Bns`), so several servers can run under one supervisor.
  """
  @spec child_spec(keyword()) :: map()
  def child_spec(opts) do
    # type and restart are written out for AtomVM's supervisor.
    %{
      id: Keyword.get(opts, :name, Bns),
      start: {Bns, :start_link, [opts]},
      type: :worker,
      restart: :permanent
    }
  end

  @doc """
  Forward lookup: the buid that holds `blid`.
  """
  @spec buid_of(binary(), keyword()) :: {:ok, binary()} | {:error, :not_found | term()}
  def buid_of(blid, opts \\ []), do: Bns.Lookup.buid_of(blid, opts)

  @doc """
  Reverse lookup: the blid held by `buid`.
  """
  @spec blid_of(binary(), keyword()) :: {:ok, binary()} | {:error, :not_found | term()}
  def blid_of(buid, opts \\ []), do: Bns.Lookup.blid_of(buid, opts)

  @doc """
  All names held by live BEAMs, as `{blid, buid}` sorted by blid.
  """
  @spec list(keyword()) :: {:ok, [{binary(), binary()}]} | {:error, term()}
  def list(opts \\ []), do: Bns.Lookup.list(opts)

  @doc """
  The state of this BEAM's name. See `Bns.Server` for how it changes.

  This is the result of the last check. If zenohd restarts and its memory
  storage loses the record, the status stays `:registered` until the next
  check (every `:check_interval`, default 60 s) puts the record again; in the
  meantime other BEAMs get `{:error, :not_found}` for the name.
  """
  @spec status(atom()) :: Bns.Server.status()
  def status(server \\ Bns), do: GenServer.call(server, :status)

  @doc """
  Returns true if `string` has the form of a UUID (8-4-4-4-12 hexadecimal
  digits with hyphens, either case). A blid never has this form, so a string
  for which this is true is a buid, and otherwise a blid.

      iex> Bns.uuid?("386066b2-b972-5297-8d92-81cd5464fe35")
      true
      iex> Bns.uuid?("cores3")
      false
  """
  @spec uuid?(term()) :: boolean()
  defdelegate uuid?(string), to: Bns.Record

  @doc "This BEAM's buid."
  @spec self_buid(atom()) :: {:ok, binary()} | {:error, :not_started}
  def self_buid(server \\ Bns) do
    with {:ok, config} <- Bns.Lookup.config(server), do: {:ok, config.buid}
  end
end
