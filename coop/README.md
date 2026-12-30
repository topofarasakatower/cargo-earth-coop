# Cargo Earth Co-op — Phases 1–4 (shared dispatch board, convoys, taxi/tow, packaging)

The co-op mod adds a **shared dispatch board** and **ETS2-style convoys** to Cargo Earth on a BeamMP + BeamNG.Earth server.

## What it does

- Every player keeps their **own career, wallet, vehicles, garage, saves, taxes, licences and progress** — nothing about a personal career is stored on the server.
- While idle and in their own car, a player publishes eligible **courier, trucking/freight, tow and taxi offers** to the shared board (about every 20 seconds).
- Taking an offer creates one **canonical shared job**. Crew members join that job ID; the server owns its stage and revision, while each client keeps a local projection for Cargo Earth driving and career flow.
- On delivery, the server issues a stable, individually addressed **server-issued grant** to each joined crew member. The final contract total is divided equally; any whole-unit remainder goes to the leader. Each member applies only their own grant to their personal wallet, and retries/reconnects cannot pay it twice.
- A canceled job reopens its board offer with a fresh expiry; delivered or failed jobs close it. The shared stage is coordinated centrally, but physical driving actions reported by clients are not cheat-proof evidence.
- The phone shows the shared stage, revision, crew roles and connection states. Rejoining resynchronizes the member projection and replays only that member's unacknowledged grants.
- **Legacy convoys:** prior convoy records and compatibility events remain supported; new shared jobs use one canonical contract rather than independent per-member copies.
- **Legacy taxi adapter:** the older `ceCoopBoardClaim` path still checks passenger-seat and career requirements before switching the claimer to Taxi mode. New shared-job joins use the canonical shared projection and fail clearly if the local career cannot support it.
- **Legacy tow adapter:** older convoy claims still normalize borrowed-trailer legs per member. New shared jobs use one canonical job and do not create independent tow-job copies.
- **Personal only:** bus, coach and company-shift jobs are not published to the board. They depend on the helper's line/station data and on swapping to a depot loaner vehicle with parking, so they are not self-contained job payloads.
- **Co-op Marketplace:** players can publish bounded public vehicle summaries and reserve a listing from the phone's separate Co-op Marketplace tab. The stock used/new/trailer markets remain local and unchanged.

## What it is not (yet)

- No shared wallet, garage or company entity. Shared-job grants are separate deposits into each member's personal career.
- Marketplace purchases are coordinated by the server, but each buyer/seller keeps their own wallet and garage local. A buyer imports the allowlisted car before the server commits; only then does each participant apply its own transaction-idempotent local debit or credit. The server stores public listing summaries and transaction metadata, never wallet balances or career saves. A sanitized transfer payload is relayed to the buyer but is not persisted in server state.
- Bus, coach and company-shift jobs remain personal because their helper/loaner state is not a self-contained shared payload. No shared wallet, garage or company entity; shared-job grants are separate deposits into each member's personal career.
- No server-side helper install and no automatic client-side activation: the host serves the patched client zip from `Resources/Client`, but each player still installs/accepts it and never keeps the original `cargo_earth` mod alongside it.
- Single-player and servers without the plugin behave exactly like stock Cargo Earth: the co-op module is a no-op when BeamMP globals or the server plugin are absent.

## Packaging (phase 4)

```
npm install
npm run build          # node coop/build.cjs
```

Build output (under `dist/`, git-ignored):

- `dist/CargoEarthCoop-0.15.0-coop.3/Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip` — the patched client mod only (zip root = `mod/cargo_earth` contents: `lua/ge/extensions/cargoEarth/...`, `scripts/cargo_earth/modScript.lua`, UI app, assets). This is the file players install and the file to copy into the server's `Resources/Client/`.
- `dist/CargoEarthCoop-0.15.0-coop.3/` and `.zip` — the host bundle:

  ```
  Resources/Server/CargoEarthCoop/main.lua       BeamMP plugin (single file)
  Resources/Server/CargoEarthCoop/data/.keep     state directory marker
  Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip
  README.md                                      project overview (root README.md)
  TECHNICAL.md                                   this technical reference
  INSTALIAVIMAS-LT.md                            Lithuanian install instructions
  ACCEPTANCE.md                                  two-client acceptance checklist
  UPDATES.md                                     how to publish a release and run the host auto-updater
  host-updater.py + host-updater.example.json    host auto-updater (Python 3.9+, stdlib)
  PROMPT-OPENCODE-LT.md                          Lithuanian prompt for an AI agent (OpenCode) to install the bundle
  LICENSE                                        MIT (modified Cargo Earth, original copyright preserved)
  ```

The build refuses to run if `package.json`, `core.lua` (`M.VERSION`), `coop.lua` (`coop.VERSION`) and the server `addon` version disagree. The zip writer is dependency-free (Node built-ins) and deterministic. `node coop/build.cjs --out <dir>` builds a bundle into another directory. See `coop/ACCEPTANCE.md` for the host + two-client manual checklist.

## Host setup

1. Run a BeamMP server alongside the BeamNG.Earth server package, with **BeamNG.Earth** playing on the same server.
2. Build (`npm run build`) and extract `dist/CargoEarthCoop-0.15.0-coop.3.zip` into the BeamMP server directory. That places the plugin at `<BeamMP server>/Resources/Server/CargoEarthCoop/main.lua`, the patched client zip at `<BeamMP server>/Resources/Client/cargo_earth_coop_0.15.0-coop.3.zip`, and keeps the `data/` directory present.
3. Start (or restart) the BeamMP server. The plugin registers its events and a sweep timer on load. Players that connect receive the client zip from `Resources/Client` (BeamMP's standard client-mod delivery); if that does not happen on your server, use the manual player install below.
4. State is persisted to `Resources/Server/CargoEarthCoop/data/state.json` (plus `.bak` as fallback and `.tmp` during atomic writes). The path is **relative to the server working directory** — if your server is started from another directory, either start it from the server root or edit `CE.config.stateFile` at the top of `main.lua`.
5. **Reset the board:** stop the server and delete `state.json`, `.bak` and `.tmp` (or only `state.json`; the plugin will also recover from `.bak` if the main file is corrupt/missing).

Server Lua compatibility: the plugin uses only BeamMP `MP`/`Util` and standard Lua `io`/`os`; it does not require any extra BeamMP plugins.

## Player setup

Each player needs:

1. **BeamNG.drive** + **BeamMP** + **BeamNG.Earth** installed and working.
2. The stock Cargo Earth helper installed by **CargoEarthSetup** (or the helper bundled with the mod).
3. The **patched Cargo Earth client mod** (`0.15.0-coop.3`) in BeamNG's `mods` folder. Normally the BeamMP server delivers `cargo_earth_coop_0.15.0-coop.3.zip` from `Resources/Client`; the manual fallback is to install that zip from the bundle/`dist`.
4. **Never keep both the original `cargo_earth` mod and the patched mod enabled at the same time** — remove or move the original ZIP out of `mods`.

In-game: connect to the BeamMP server, choose a career, be in your own vehicle with no active job for a few seconds. The Work tab shows the shared board, open offers, canonical crew/stage and next action. Take an offer to create a shared job or join an existing one. If the server does not run the plugin or the mod version is not accepted, the card reports `unavailable` / `outdated` and stock single-player behaviour continues normally.

## Protocol summary

All messages are JSON objects sent through BeamMP client/server events. `proto = 1`, addon version `0.15.0-coop.3`.

| Direction | Event | Payload |
|---|---|---|
| C → S | `ceCoopHello` | `{proto=1, addon='0.15.0-coop.3'}` |
| S → C | `ceCoopWelcome` | `{proto, serverId, playerKey, rev, board=[summary...], convoys=[convoyView...], online=[{key,name}...], config={offerTtlSeconds, maxOffersPerPublisher, convoyTtlSeconds, maxConvoySize}}` |
| S → C | `ceCoopRefused` | `{reason='version'\|'config'}` |
| C → S | `ceCoopBoardPublish` | `{offers=[{kind, convoyable?, summary, job}...]}` |
| S → C (to all welcomed) | `ceCoopBoard` | `{rev, board=[summary...], convoys=[convoyView...], online=[{key,name}...]}` |
| S → C (to publisher) | `ceCoopBoardError` | `{err='too_large'\|'bad_request'\|...}` |
| C → S | `ceCoopBoardClaim` | `{boardId}` |
| S → C (to claimer) | `ceCoopClaimResult` | `{boardId, ok=true, job=<full job>, convoyId?=<id if a convoy was opened>}` or `{boardId, ok=false, err='gone'\|'taken'\|'expired'\|'bad_request'\|'too_large'}` |
| C → S | `ceCoopBoardClose` | `{boardId, outcome='delivered'\|'canceled'\|'failed'}` |
| C → S | `ceCoopConvoyJoin` | `{convoyId}` |
| S → C (to joiner) | `ceCoopConvoyJob` | `{convoyId, ok=true, job=<leader's job to clone>}` or `{convoyId, ok=false, err='gone'\|'expired'\|'closed'\|'full'\|'bad_request'}` |
| C → S | `ceCoopConvoyUpdate` | `{convoyId, status='delivered'\|'canceled'}` (sent by a joiner when their own copy ends) |
| S → all welcomed | `ceCoopBoard` | broadcast after any board/convoy change (publish, claim, close, expiry, join/leave, convoy update) or when a player joins/leaves |
| C → S | `ceCoopSharedJoin` | `{boardId}` to claim/create, or `{jobId}` to join the canonical job |
| S → crew member | `ceCoopSharedJob` | `{job=<member-scoped canonical snapshot>}` |
| C → S | `ceCoopSharedTransition` | `{jobId, expectedRev, action, totalPay?}`; server validates membership and stage/revision |
| S → grant recipient | `ceCoopSharedGrant` | `{jobId, grantId, amount, outcome, title}` |
| C → S | `ceCoopSharedGrantAck` | `{grantId}`; only the grant recipient can acknowledge |
| S → requester | `ceCoopSharedError` | `{jobId?, boardId?, err}` for rejected shared requests |
| C → S | `ceCoopMarketPublish` / `ceCoopMarketWithdraw` | bounded public listing summary / `{listingId}`; only listing owner may withdraw |
| C → S | `ceCoopMarketReserve` | `{listingId, listingRev, txId}`; server checks owner, open state, revision and expiry |
| C → S | `ceCoopMarketSellerConfirm` | `{txId, listingRev, car}`; bounded allowlisted transfer is relayed only to the buyer |
| S → C | `ceCoopMarketState` / `ceCoopMarketTransfer` / `ceCoopMarketResult` | public listing state, participant-scoped transaction metadata, ephemeral buyer transfer, and request result |
| C → S | `ceCoopMarketCommit` / `ceCoopMarketAbort` / `ceCoopMarketReceiptAck` | transaction phase / participant receipt acknowledgment |

The shared-job events above are registered alongside the legacy board/convoy and disconnect/sweep events.

Board state on the server: `{schema=1, serverId, rev, seq, convoySeq, sharedSeq, offers=[offer...], convoys=[convoy...], sharedJobs=[job...]}`. A shared job has one `jobId`, server-owned `stage`/`rev`, leader and crew membership, source offer/job and terminal grant ledger. Views are member-scoped; grant IDs and amounts are not sent to other members. Legacy offer and convoy fields remain for schema-1 compatibility.

Board rules (server, pure functions in `main.lua`):

- A publisher's open/claimed offers are replaced atomically on each publish; at most `maxOffersPerPublisher` descriptors per publish, and encoded publish payload larger than `maxPublishBytes` is rejected (`too_large`).
- A shared-job claim on an open, unexpired offer creates one canonical job; retries by the same leader return the same job. Crew joins and legal stage transitions update its server revision; stale revisions and non-members are refused.
- On delivery, the server creates one stable grant per joined member, divides the integer total equally and gives any remainder to the leader. Acknowledgment only succeeds for the grant recipient.
- `canceled` reopens the offer with a refreshed TTL; `delivered`/`failed` removes it; closing an unknown `boardId` is a no-op; closing someone else's offer is refused (`not_yours`).
- Expired open offers are removed by the sweep; claimed offers whose claimer has been offline for at least `claimOfflineTtlSeconds` are removed too.
- Legacy convoy operations remain separate compatibility behavior; they do not represent canonical shared-job state.
- Legacy convoy close/update and expiry behavior remains for schema-1 compatibility. Shared jobs use their own member statuses, server stage/revision and grant ledger; they are not modeled as independent convoy copies.
- Persistence writes `state.tmp`, keeps the previous state as `state.bak`, then renames temp over main; loads fall back to `.bak` and start empty if both are unusable/corrupt. Phase-1 state files (no `convoys`/`convoySeq`) load unchanged.

## Server config keys and defaults

At the top of `coop/server/CargoEarthCoop/main.lua` (`CE.config`):

| Key | Default | Meaning |
|---|---|---|
| `proto` | `1` | Protocol version; must match the client's `coop.PROTO`. |
| `addon` | `'0.15.0-coop.3'` | Accepted client mod version. |
| `offerTtlSeconds` | `600` | How long an open offer stays on the board. |
| `claimOfflineTtlSeconds` | `1800` | How long a claimed job survives after its claimer disconnects. |
| `sweepIntervalMs` | `5000` | Timer interval for expiry/offline sweeps. |
| `maxOffersPerPublisher` | `30` | Max offers accepted in one publish request. |
| `maxPublishBytes` | `65536` | Max encoded publish payload size. |
| `stateFile` | `'Resources/Server/CargoEarthCoop/data/state.json'` | State file path relative to the server working directory. |
| `convoyTtlSeconds` | `7200` | How long a convoy exists before the sweep removes it. |
| `maxConvoySize` | `4` | Maximum members in one convoy (leader included). |
| `maxConvoys` | `32` | Maximum concurrent convoys; claims beyond that stay plain claims with no convoy. |
| `announce` | `true` | Send short chat notices for convoy start/join/end via server `MP.SendChatMessage(-1, text)`. Set `false` to silence; check the in-game chat signature. |

## Running the tests

```powershell
npm install
npm test
```

The suite runs in Node with fengari (Lua 5.3 in JS) plus Node-side checks. Co-op-specific tests:

- `tests/coop-server.lua` — server pure ops (publish validation, claim races/idempotency, close/reopen/remove, expiry/offline sweep) and runtime/persistence (atomic save, `.bak` fallback, corrupt state handling, loopback wiring).
- `tests/coop-client.lua` — client protocol/session lifecycle, canonical shared projection, own-grant application/acknowledgment, duplicate replay protection and phone state projection.
- `tests/coop-convoy.lua` — legacy phase-2 convoy compatibility: server/runtime convoy operations, disconnect/reconnect, sweep, phase-1 state compatibility, announcements, protocol and client session behavior.
- `tests/coop-adapters.lua` - legacy phase-3 taxi/tow adapters (requirements, convoyability, claim/join copies and tow-borrow normalization), client publish in taxi/trucking/bus modes and the taxi-mode acceptance guard. These compatibility tests do not describe the canonical shared-job projection.
- `tests/coop-loopback.lua` — verifies canonical shared-job ID/stage fanout, reconnect, 101-unit split and recipient-scoped idempotent grants, alongside legacy cases.
- Marketplace loopback coverage checks the sanitized seller-to-buyer relay, buyer import before commit, local idempotent settlement, participant-scoped state, replay and reconnect behavior. The test does not prove live BeamMP delivery or physical vehicle behavior.
- `tests/run.cjs` - source-hook assertions that `core.lua` wires co-op lifecycle, job-end hooks (deliver/cancel/fail), phone state/actions (`coopTake`, `coopJoinConvoy`, `coopRefresh` regenerating offers and allowing taxi mode) and that `M.takeJob` checks the taxi ride can be accepted before switching to taxi mode; it also runs `tests/coop-build.cjs`.
- `tests/coop-build.cjs` - phase 4 build tests: version agreement and loud `VERSION_ERROR` on drift, zip round-trip/binary/path-safety/backslash normalisation, client zip contents and absence of any original/stock cargo_earth zip, bundle folder and bundle zip layout, deterministic rebuild.
- `tests/phone.cjs` – phone template/action assertions for the co-op card and canonical shared-job crew/stage/next-action projection.
- `coop/ACCEPTANCE.md` – the host + two-client manual acceptance checklist.
- `coop/UPDATES.md` + `tests/test_coop_updater.py` – releasing updates (`.github/workflows/coop-release.yml` publishes the bundle on a `v*` tag) and the host auto-updater (`host-updater.py`: GitHub Releases or a custom `feed_url`, SHA-256 check, backup + atomic file replace, old co-op client zips removed, `data/state.json` untouched, optional restart command).

## Known limitations and open in-game items

- **Not yet tested live** against a real BeamMP server, real BeamNG.Earth `mpsession`, and two game clients. The following need in-game validation by the host:
  - The actual BeamMP server working directory, and therefore whether the default relative `stateFile` lands inside `Resources/Server/CargoEarthCoop/data/`.
  - BeamMP/BeamNG.Earth client event payload limits (a full job JSON can be a few KB; publish batches are capped at `maxPublishBytes`).
  - Availability and behaviour of `jsonEncode`/`jsonDecode` in the BeamMP client environment alongside BeamNG.Earth (Earth's own `mpsession.lua` already uses JSON, but the co-op event path is untested in-game).
  - Whether BeamMP's `onPlayerDisconnect` and `MP.CreateEventTimer` signatures match the wiring here.
  - Whether BeamMP event size limits accept a publish batch up to `maxPublishBytes` (65536 bytes); when a batch is too large the client shows "Offers are too large to publish." and nothing is replaced on the board.
- Marketplace expiry is enforced by the server when reserving; the phone also disables expired listings using the client clock, so a client clock that differs from the server may make the display early or late. The reserve response remains authoritative.
- Jobs tied to the publisher's own trailer (`haul.pool`, e.g. trailer home deliveries / own-trailer hauls) and company shifts are not published to the shared board, because they only work for the player who owns that equipment or shift.
- Offers already on the board stay available until their TTL (`offerTtlSeconds`, default 10 min) even if the publisher takes another job or leaves their car. A shared projection that the local career cannot support fails clearly; it is never silently downgraded to an independent job.
- Player identity is the server's name+IP key fallback (`CE.playerKey`); two players behind the same IP with the same name would share a key and could replace each other's open offers.
- **Refresh offers** regenerates the local offer batch (same rules as the phone's normal offer ping) and republishes it to the board.
- Legacy convoys have no **Leave** action and no convoy card on the active-job driving screen. New shared jobs use one canonical job and shared stage, not independent per-member route copies.
- Convoy creation is limited to `maxConvoys` at a time; when the limit is reached a claim still succeeds as a plain claim with no `convoyId`.
- Chat notices use `MP.SendChatMessage(-1, text)`; verify that signature in-game or set `announce = false`.
- A shared-job member must have no active job before joining (stock one-active-job rule); unsupported projections are refused instead of replacing existing work.
- Taxi and tow are covered by automated tests only; the in-game behaviour still needs manual validation: claiming a taxi ride should switch the work mode to Taxi (mode UI, taxi eligibility hint, passengers boarding), and a tow claim without a trailer should add the borrowed-trailer legs (workshop start, pay, minutes) to the claimer only, while a claimer with their own trailer should get the plain roadside pickup.
- Bus, coach and company-shift jobs are personal and never appear on the shared board; taxi offers are shared but cannot be joined as a convoy.
- The taxi mode switch on claim only happens when the stock take path will accept the ride (no active job, not employed, no pending career/parts, not a loaner, eligible vehicle and enough seats); otherwise the claim is refused without changing mode or offers, and the board entry is closed as `failed`.
- Packaging is done (`npm run build`, bundle layout above); the two-client acceptance run on the real server is still to be done by the host using `coop/ACCEPTANCE.md` (server-side `Resources/Client` delivery is BeamMP's standard mechanism and has not been verified live).
- The Marketplace is client-coordinated, not cheat-proof escrow. Do not treat it as proof of physical delivery, secure payment custody, or protection against a dishonest client. The stock buy-damaged → repair → resell loop remains local and unchanged.
- Compatibility: tested in Node/fengari; Lua bitwise ops were avoided on the client path for fengari 0.1.5.
