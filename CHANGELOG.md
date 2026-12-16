# Changelog

Decision numbers refer to [docs/design_notes.md](https://github.com/biyooon-ex/bns/blob/main/docs/design_notes.md)
(in Japanese).

## v0.2.2 (2026-12-16)

Same code and documents as v0.2.1. Merges a README edit made on GitHub.

## v0.2.1 (2026-12-16)

First release on Hex. No change to the API.

### Documentation

- bns now stands for Biyooon Name System (was BEAM Name System).
- README: install from Hex (`{:bns, "~> 0.2.1"}`). Links to files in the
  repository point to GitHub, so they work on HexDocs.
- README, Notes for ESP32: zenoh-pico receives one value of at most about
  3,900 bytes by default (`FRAG_MAX_SIZE` 4096); a larger one is silently not
  received. The liveness answer grows by about 180 bytes per session connected
  to the router, so an ESP32 with the default limit sees `{:error, :no_router}`
  beyond about 19 sessions. Build the firmware with a larger `FRAG_MAX_SIZE`
  to raise the limit.

## v0.2.0 (2026-12-11)

Changes requested by migsvtree and phototaxis. Checked on the BEAM (Mac) and on
ESP32 (M5Stack CoreS3).

### Breaking

- A blid that has the form of a UUID (8-4-4-4-12 hexadecimal digits with
  hyphens, either case) is refused with `{:error, :invalid_blid}`, so that a
  UUID is always a buid (decision 33).

### Added

- `Bns.start_link/1` takes `:session` and `:zid` as `{M, F, A}` as well as
  values. The MFA is called when bns starts, so bns can be a supervisor child
  after the process that holds the session (decision 30).
- `Bns.child_spec/1`. The child id is the `:name` option (default `Bns`).
- `Bns.Zenoh` is now a public API: `put/4`, `get/4`, `delete/3`, `zid/2`,
  `default_impl/0`, `timestamp_time/1` (decision 31).
- `Bns.Zenoh.watch/5`, `unwatch/1` and `set_poll_interval/2`: tell a process
  the current and then each newer value under a key expression, as
  `{:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}`. A subscriber
  on Zenohex, polling with get on ZenohexPico (default every 1000 ms).
  Deletions are not told (decision 32).
- `Bns.uuid?/1`: tells a buid from a blid (decision 33).

### Changed

- The liveness get (`@/*/router`) is tried again twice, 5 ms apart, when it
  gives no answer, before lookups give `{:error, :no_router}` (decision 34).

### Documentation

- README: running bns under a supervisor, the `Bns.Zenoh` layer,
  `{:error, :not_found}` versus `{:error, :no_router}`, what happens after
  zenohd restarts, and that `:registered` is the result of the last check
  (decision 35).

## v0.1.0 (2026-12-10)

First version.

- Claims a name (blid) for this BEAM over Zenoh and keeps it: records in a
  zenohd storage, liveness from the router's admin space, the oldest claim
  wins.
- Forward and reverse lookups (`Bns.buid_of/2`, `Bns.blid_of/2`) and the list
  of names (`Bns.list/1`), with a cache and `fresh: true`.
- A buid fixed to the device (`Bns.Buid`).
- Runs on Zenohex (BEAM, Nerves) and ZenohexPico (AtomVM on ESP32).
