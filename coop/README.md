# Cargo Earth Co-op — Phases 1–4 (shared dispatch board, convoys, taxi/tow, packaging)

The co-op mod adds a **shared dispatch board** and **ETS2-style convoys** to Cargo Earth on a BeamMP + BeamNG.Earth server.

## What it does

- Every player keeps their **own career, wallet, vehicles, garage, saves, taxes, licences and progress** — nothing about a personal career is stored on the server.
- While a player is online, free (no active job), in one of their own cars, the mod publishes their current **courier, trucking/freight (including special and heavy hauls), tow and taxi offers** to the shared board (every ~20 s). Courier, trucking and tow offers are **convoyable**; taxi rides are not.
- Any player on the server can open the phone → **Work** tab → **Co-op shared board** and press **Take** on an offer. The job is injected into the claimer's own career; they drive and deliver it in their own vehicle and are paid into their own wallet. The publisher keeps their own copy of the offer in their own career.
- When the claimer delivers, cancels or fails the job, the board entry is closed (`delivered`/`failed` removes it; `canceled` puts it back with a fresh expiry).
- The phone card also shows who is online on the co-op board.
- **Convoys (phase 2):** claiming a convoyable offer also opens a convoy for it. Other players see it under **Convoys** in the shared board card and press **Join**; each member (up to `maxConvoySize`) hauls their *own copy* of the job to the same destination in their own vehicle and is paid into their own wallet. Member statuses (`joined`, `offline`, `delivered`, `canceled`) are shown on the phone; the server sends a chat notice when a convoy is started, joined or ended (`announce`, optional).
- A convoy lives for `convoyTtlSeconds`; it disappears when every member has delivered or canceled. A joiner must have no active job (the stock one-active-job rule). If the leader cancels, joining closes but the convoy keeps tracking the remaining members until they finish or the TTL runs out. If a member finishes or cancels their copy while disconnected from the server, the membership is reported as `canceled` automatically on their next join (a leader who returns without the job also closes the stuck claimed board offer); an invalid job sent to a joiner is refused with a `canceled` update so the membership does not leak. **Take** and **Join** are disabled while the other request is still pending.
- **Taxi (phase 3):** a taxi ride is published from the publisher's taxi offers with requirements `Taxi, 1 seat` / `Taxi, N seats`. Claiming it switches the claimer's work mode to **Taxi** first, but only when the stock take path will accept the ride (no active job, not employed, no pending career/parts, not a loaner car, taxi-eligible vehicle with enough passenger seats); a refused claim leaves the player's mode and offers untouched. Taxi offers are never convoyable: a claim creates no convoy and cannot be joined.
- **Tow (phase 3):** trucking offers that are tow jobs publish with kind `tow` and convoyable `true`; requirement labels are `Tow hitch` (light), `Tow hitch, small car trailer` (small) and `Tractor, flatbed` (heavy). A published tow job never carries borrowed-trailer legs (the publisher's `tow.borrow` state, leg pay and minutes are removed by the descriptor); each claimer and convoy joiner gets the empty-trailer legs added to their own job copy from their own trailer and position by the stock take path, while the board's copy stays unchanged for later joiners.
- **Personal only:** bus, coach and company-shift jobs are not published to the board. They depend on the helper's line/station data and on swapping to a depot loaner vehicle with parking, so they are not self-contained job payloads.

## What it is not (yet)

- No shared money, shared garage or shared company entity; "working for the same firm" means using the same shared board and convoys.
- **Bus, coach and company-shift** jobs stay personal and are not shared (see above). Taxi rides are shared but solo (not convoyable).
- No Leave action for a convoy and no convoy card on the driving screen yet (optional later).
- No server-side helper install and no automatic client-side activation: the host serves the patched client zip from `Resources/Client`, but each player still installs/accepts it and never keeps the original `cargo_earth` mod alongside it.
- Single-player and servers without the plugin behave exactly like stock Cargo Earth: the co-op module is a no-op when BeamMP globals or the server plugin are absent.

## Packaging (phase 4)

```
npm install
npm run build          # node coop/build.cjs
```

Build output (under `dist/`, git-ignored):

- `dist/cargo_earth_coop_0.15.0-coop.2.zip` — the patched client mod only (zip root = `mod/cargo_earth` contents: `lua/ge/extensions/cargoEarth/...`, `scripts/cargo_earth/modScript.lua`, UI app, assets). This is the file players install and the file to copy into the server's `Resources/Client/`.
- `dist/cargo-earth-coop-0.15.0-coop.2/` and `.zip` — the host bundle:

  ```
  Resources/Server/CargoEarthCoop/main.lua       BeamMP plugin (single file)
  Resources/Server/CargoEarthCoop/data/.keep     state directory marker
  Resources/Client/cargo_earth_coop_0.15.0-coop.2.zip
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
2. Build (`npm run build`) and extract `dist/cargo-earth-coop-0.15.0-coop.2.zip` into the BeamMP server directory. That places the plugin at `<BeamMP server>/Resources/Server/CargoEarthCoop/main.lua`, the patched client zip at `<BeamMP server>/Resources/Client/cargo_earth_coop_0.15.0-coop.2.zip`, and keeps the `data/` directory present.
3. Start (or restart) the BeamMP server. The plugin registers its events and a sweep timer on load. Players that connect receive the client zip from `Resources/Client` (BeamMP's standard client-mod delivery); if that does not happen on your server, use the manual player install below.
4. State is persisted to `Resources/Server/CargoEarthCoop/data/state.json` (plus `.bak` as fallback and `.tmp` during atomic writes). The path is **relative to the server working directory** — if your server is started from another directory, either start it from the server root or edit `CE.config.stateFile` at the top of `main.lua`.
5. **Reset the board:** stop the server and delete `state.json`, `.bak` and `.tmp` (or only `state.json`; the plugin will also recover from `.bak` if the main file is corrupt/missing).

Server Lua compatibility: the plugin uses only BeamMP `MP`/`Util` and standard Lua `io`/`os`; it does not require any extra BeamMP plugins.

## Player setup

Each player needs:

1. **BeamNG.drive** + **BeamMP** + **BeamNG.Earth** installed and working.
2. The stock Cargo Earth helper installed by **CargoEarthSetup** (or the helper bundled with the mod).
3. The **patched Cargo Earth client mod** (`0.15.0-coop.2`) in BeamNG's `mods` folder. Normally the BeamMP server delivers `cargo_earth_coop_0.15.0-coop.2.zip` from `Resources/Client`; the manual fallback is to install that zip from the bundle/`dist`.
4. **Never keep both the original `cargo_earth` mod and the patched mod enabled at the same time** — remove or move the original ZIP out of `mods`.

In-game: connect to the BeamMP server, choose a career, be in your own vehicle with no active job for a few seconds. The Work tab shows the **Co-op shared board** card: `Online` (with player names), `Open` offers with **Take**, **Refresh offers**, claimed/expired states, and notices (e.g. "Job was already taken", "Co-op server unavailable"). Below the offers, the **Convoys** list shows active convoys with their members' statuses and a **Join** button (enabled when you have no active job, the convoy is open and not full). Taking a convoyable offer yourself creates a convoy; you are its leader. If the server does not run the plugin or the mod version is not accepted, the card reports `unavailable` / `outdated` and stock single-player behaviour continues normally.

## Protocol summary

All messages are JSON objects sent through BeamMP client/server events. `proto = 1`, addon version `0.15.0-coop.2`.

| Direction | Event | Payload |
|---|---|---|
| C → S | `ceCoopHello` | `{proto=1, addon='0.15.0-coop.2'}` |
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

Server-internal BeamMP events registered by the plugin: `ceCoopHello`, `ceCoopBoardPublish`, `ceCoopBoardClaim`, `ceCoopBoardClose`, `ceCoopConvoyJoin`, `ceCoopConvoyUpdate`, `onPlayerDisconnect`, and the timer event `ceCoopSweep`.

Board state on the server: `{schema=1, serverId, rev, seq, convoySeq, offers=[offer...], convoys=[convoy...]}`. Each offer: `{boardId, kind, convoyable, summary, job, publishedBy, publishedByName, state='open'|'claimed', claimedBy?, claimedByName?, claimedAt?, publishedAt, expiresAt, convoyId?}`. Each convoy: `{convoyId='c<n>', boardId, kind, summary, leaderJob, leaderKey, leaderName, joinOpen, createdAt, expiresAt, members=[{key, name, status='joined'|'offline'|'delivered'|'canceled', joinedAt, updatedAt?}...]}`. Summary views (`summaryView`, `convoyView`) sent in broadcasts never include the full `job` / `leaderJob`; only a successful claim or convoy-join result carries a job to the requester. `playerKey` is a small non-cryptographic hex hash of `name|ip` (used to tell publishers/claimers/members apart, not for security).

Board rules (server, pure functions in `main.lua`):

- A publisher's open/claimed offers are replaced atomically on each publish; at most `maxOffersPerPublisher` descriptors per publish, and encoded publish payload larger than `maxPublishBytes` is rejected (`too_large`).
- A claim on an open, unexpired offer succeeds once; retries by the same claimer are idempotent and return the same job.
- `canceled` reopens the offer with a refreshed TTL; `delivered`/`failed` removes it; closing an unknown `boardId` is a no-op; closing someone else's offer is refused (`not_yours`).
- Expired open offers are removed by the sweep; claimed offers whose claimer has been offline for at least `claimOfflineTtlSeconds` are removed too.
- The first claim of a convoyable offer (when fewer than `maxConvoys` exist) opens a convoy with the claimer as leader and returns `convoyId`; further claims just claim the offer. A joiner receives the leader's job, and the client clones it with `job.coop = {convoyId=...}` and its own id (`<id>:convoy:<convoyId>`), then re-validates it against their own vehicle/career exactly like a claimed job. Joining is idempotent while the member is `joined`/`offline`, refused (`closed`) once they have delivered/canceled, when `joinOpen` is false, or when the convoy is `full`.
- When the leader closes the job, the leader's membership is settled inside `CE.close`: `canceled` reopens the offer with a refreshed TTL and closes joining (`joinOpen=false`); `delivered`/`failed` removes the offer. A joiner's own copy ending sends `ceCoopConvoyUpdate` (`delivered`/`canceled`). The convoy is removed when every member is `delivered`/`canceled`; a convoy older than `convoyTtlSeconds` is removed by the sweep. A player disconnected with no other session is marked `offline`; members offline for `claimOfflineTtlSeconds` become `canceled` (leader: `joinOpen=false`); reconnecting (re-hello) turns `offline` back to `joined`.
- Persistence writes `state.tmp`, keeps the previous state as `state.bak`, then renames temp over main; loads fall back to `.bak` and start empty if both are unusable/corrupt. Phase-1 state files (no `convoys`/`convoySeq`) load unchanged.

## Server config keys and defaults

At the top of `coop/server/CargoEarthCoop/main.lua` (`CE.config`):

| Key | Default | Meaning |
|---|---|---|
| `proto` | `1` | Protocol version; must match the client's `coop.PROTO`. |
| `addon` | `'0.15.0-coop.2'` | Accepted client mod version. |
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
- `tests/coop-client.lua` — client protocol helpers (`sanitize` drops functions/cycles/non-finite values, offer descriptor for courier/trucking, claimed-job copy) and session lifecycle (no-op without BeamMP, handshake and retry, refused/outdated status, board revision gating, publish cadence, claim injection via `core.takeJob`, claim failure closes the offer, single close per job, expired job reconciliation, phone state projection).
- `tests/coop-convoy.lua` — phase 2: server pure and runtime convoy ops (convoy creation on claim, `convoyView`, join/idempotency/full/closed/gone/expired, leader close sync, `convoyUpdate`, disconnect/reconnect, sweep, phase-1 state compatibility, announcements, install wiring); protocol (`claimJob` with `convoyId`, `joinJob`); client session (welcome/board convoy projection, `joinConvoy`, convoy job injection and failure report, job-end updates with `'b:'`/`'v:'` dedupe, pending timeouts, busy notice, flags).
- `tests/coop-adapters.lua` - phase 3: taxi and tow descriptors (requirement labels, `convoyable` flags, claims/join copies), client publish in taxi/trucking/bus modes, taxi claim injection via the claim-result path, and tow borrow normalisation (published tow jobs carry no borrowed-trailer legs; each claimer's copy gets them from its own position without touching the board copy or the publisher's offer; legacy payloads fall back to the pure tow rules). `tests/career.lua` adds a behavioural test that `M.takeJob` switches to Taxi only for an acceptable ride and leaves mode and offers untouched otherwise.
- `tests/coop-loopback.lua` — two/three fake clients through the real server runtime with an in-memory transport and token JSON: claim race (one winner), convoy join with equivalent jobs on both clients, both deliver, one cancels and a third joins, leader cancels/join closes/remaining member finishes, disconnect → offline → reconnect → offline TTL cancel, convoy TTL expiry, server restart persistence and re-hello, join of a missing convoy, equipment mismatch reporting `canceled`, job finished while away (rejoin reconciliation), and scenario 11: solo taxi claim creates no convoy while a tow claim opens a convoy a third client can join with an isolated copy.
- `tests/run.cjs` - source-hook assertions that `core.lua` wires co-op lifecycle, job-end hooks (deliver/cancel/fail), phone state/actions (`coopTake`, `coopJoinConvoy`, `coopRefresh` regenerating offers and allowing taxi mode) and that `M.takeJob` checks the taxi ride can be accepted before switching to taxi mode; it also runs `tests/coop-build.cjs`.
- `tests/coop-build.cjs` - phase 4 build tests: version agreement and loud `VERSION_ERROR` on drift, zip round-trip/binary/path-safety/backslash normalisation, client zip contents and absence of any original/stock cargo_earth zip, bundle folder and bundle zip layout, deterministic rebuild.
- `tests/phone.cjs` – phone template/action assertions for the co-op card (`s.coop`, **Take**, **Refresh offers**, **Convoys**, **Join**, status messages).
- `coop/ACCEPTANCE.md` – the host + two-client manual acceptance checklist.
- `coop/UPDATES.md` + `tests/test_coop_updater.py` – releasing updates (`.github/workflows/coop-release.yml` publishes the bundle on a `v*` tag) and the host auto-updater (`host-updater.py`: GitHub Releases or a custom `feed_url`, SHA-256 check, backup + atomic file replace, old co-op client zips removed, `data/state.json` untouched, optional restart command).

## Known limitations and open in-game items

- **Not yet tested live** against a real BeamMP server, real BeamNG.Earth `mpsession`, and two game clients. The following need in-game validation by the host:
  - The actual BeamMP server working directory, and therefore whether the default relative `stateFile` lands inside `Resources/Server/CargoEarthCoop/data/`.
  - BeamMP/BeamNG.Earth client event payload limits (a full job JSON can be a few KB; publish batches are capped at `maxPublishBytes`).
  - Availability and behaviour of `jsonEncode`/`jsonDecode` in the BeamMP client environment alongside BeamNG.Earth (Earth's own `mpsession.lua` already uses JSON, but the co-op event path is untested in-game).
  - Whether BeamMP's `onPlayerDisconnect` and `MP.CreateEventTimer` signatures match the wiring here.
  - Whether BeamMP event size limits accept a publish batch up to `maxPublishBytes` (65536 bytes); when a batch is too large the client shows "Offers are too large to publish." and nothing is replaced on the board.
- Jobs tied to the publisher's own trailer (`haul.pool`, e.g. trailer home deliveries / own-trailer hauls) and company shifts are not published to the shared board, because they only work for the player who owns that equipment or shift.
- Offers already on the board stay claimable until their TTL (`offerTtlSeconds`, default 10 min) even if the publisher takes another job or leaves their car; a claimed snapshot is self-contained and is re-validated against the claimer's own vehicle and career when taken.
- Player identity is the server's name+IP key fallback (`CE.playerKey`); two players behind the same IP with the same name would share a key and could replace each other's open offers.
- **Refresh offers** regenerates the local offer batch (same rules as the phone's normal offer ping) and republishes it to the board.
- Convoys have no **Leave** action and no convoy card on the active-job driving screen yet; a joiner leaves a convoy by canceling or delivering their own job copy. There are no shared route objectives: every member drives their own copy to the same destination.
- Convoy creation is limited to `maxConvoys` at a time; when the limit is reached a claim still succeeds as a plain claim with no `convoyId`.
- Chat notices use `MP.SendChatMessage(-1, text)`; verify that signature in-game or set `announce = false`.
- A joiner must have no active job (stock one-active-job rule); the phone's **Join** button is disabled while a job is active and `coop.joinConvoy` refuses with "Finish your active job first.".
- Taxi and tow are covered by automated tests only; the in-game behaviour still needs manual validation: claiming a taxi ride should switch the work mode to Taxi (mode UI, taxi eligibility hint, passengers boarding), and a tow claim without a trailer should add the borrowed-trailer legs (workshop start, pay, minutes) to the claimer only, while a claimer with their own trailer should get the plain roadside pickup.
- Bus, coach and company-shift jobs are personal and never appear on the shared board; taxi offers are shared but cannot be joined as a convoy.
- The taxi mode switch on claim only happens when the stock take path will accept the ride (no active job, not employed, no pending career/parts, not a loaner, eligible vehicle and enough seats); otherwise the claim is refused without changing mode or offers, and the board entry is closed as `failed`.
- Packaging is done (`npm run build`, bundle layout above); the two-client acceptance run on the real server is still to be done by the host using `coop/ACCEPTANCE.md` (server-side `Resources/Client` delivery is BeamMP's standard mechanism and has not been verified live).
- Personal-to-personal used-car selling to another player is not part of v1; the stock buy-damaged → repair → resell loop in the personal career is unchanged and works in co-op.
- Compatibility: tested in Node/fengari; Lua bitwise ops were avoided on the client path for fengari 0.1.5.
