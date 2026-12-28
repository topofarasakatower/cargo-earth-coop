# Cargo Earth Co-op — Phase 1 (shared dispatch board)

Phase 1 adds a **shared dispatch board** to Cargo Earth on a BeamMP + BeamNG.Earth server.

## What it does

- Every player keeps their **own career, wallet, vehicles, garage, saves, taxes, licences and progress** — nothing about a personal career is stored on the server.
- While a player is online, free (no active job), in one of their own cars, the mod publishes their current **courier and trucking offers** to the shared board (every ~20 s).
- Any player on the server can open the phone → **Work** tab → **Co-op shared board** and press **Take** on an offer. The job is injected into the claimer's own career; they drive and deliver it in their own vehicle and are paid into their own wallet. The publisher keeps their own copy of the offer in their own career.
- When the claimer delivers, cancels or fails the job, the board entry is closed (`delivered`/`failed` removes it; `canceled` puts it back with a fresh expiry).
- The phone card also shows who is online on the co-op board.

## What it is not (yet)

- No shared money, shared garage or shared company entity; "working for the same firm" in phase 1 means using the same shared board.
- No convoys yet — players cannot yet join one job together and haul to the same destination. That is **phase 2**.
- Only **courier** and **trucking** jobs are shared in phase 1. Taxi, bus, coach and tow adapters come in **phase 3**.
- No automatic client mod packaging / server-side `Resources/Client` delivery yet (phase 4).
- Single-player and servers without the plugin behave exactly like stock Cargo Earth: the co-op module is a no-op when BeamMP globals or the server plugin are absent.

## Host setup (phase 1 testing)

1. Run a BeamMP server alongside the BeamNG.Earth server package, with **BeamNG.Earth** playing on the same server.
2. Copy the single plugin file into the server resources:

   ```
   coop/server/CargoEarthCoop/main.lua  →  <BeamMP server>/Resources/Server/CargoEarthCoop/main.lua
   ```

3. Create the data directory: `<BeamMP server>/Resources/Server/CargoEarthCoop/data/`.
4. Start (or restart) the BeamMP server. The plugin registers its events and a sweep timer on load.
5. State is persisted to `Resources/Server/CargoEarthCoop/data/state.json` (plus `state.bak` as fallback and `state.tmp` during atomic writes). The path is **relative to the server working directory** — if your server is started from another directory, either start it from the server root or edit `CE.config.stateFile` at the top of `main.lua`.
6. **Reset the board:** stop the server and delete `state.json`, `state.bak` and `state.tmp` (or only `state.json`; the plugin will also recover from `.bak` if the main file is corrupt/missing).

Server Lua compatibility: the plugin uses only BeamMP `MP`/`Util` and standard Lua `io`/`os`; it does not require any extra BeamMP plugins.

## Player setup (phase 1 testing)

Each player needs:

1. **BeamNG.drive** + **BeamMP** + **BeamNG.Earth** installed and working.
2. The stock Cargo Earth helper installed by **CargoEarthSetup**.
3. The **patched Cargo Earth client mod** (`0.15.0-coop.1`) in BeamNG's `mods` folder. For phase 1 this is a manual file replacement: build/zip the `mod/cargo_earth` folder with the patched `lua/ge/extensions/cargoEarth/{core,coop,coop_protocol}.lua` and `ui/modules/apps/CargoEarthPhone/app.js` (and the rest of the mod as stock), replacing the original mod ZIP.
4. **Never keep both the original `cargo_earth` mod and the patched mod enabled at the same time** — remove or move the original ZIP out of `mods`.

In-game: connect to the BeamMP server, choose a career, be in your own vehicle with no active job for a few seconds. The Work tab shows the **Co-op shared board** card: `Online` (with player names), `Open` offers with **Take**, **Refresh offers**, claimed/expired states, and notices (e.g. "Job was already taken", "Co-op server unavailable"). If the server does not run the plugin or the mod version is not accepted, the card reports `unavailable` / `outdated` and stock single-player behaviour continues normally.

## Protocol summary

All messages are JSON objects sent through BeamMP client/server events. `proto = 1`, addon version `0.15.0-coop.1`.

| Direction | Event | Payload |
|---|---|---|
| C → S | `ceCoopHello` | `{proto=1, addon='0.15.0-coop.1'}` |
| S → C | `ceCoopWelcome` | `{proto, serverId, playerKey, rev, board=[summary...], online=[{key,name}...], config={offerTtlSeconds, maxOffersPerPublisher}}` |
| S → C | `ceCoopRefused` | `{reason='version'\|'config'}` |
| C → S | `ceCoopBoardPublish` | `{offers=[{kind, convoyable?, summary, job}...]}` |
| S → C (to all welcomed) | `ceCoopBoard` | `{rev, board=[summary...], online=[{key,name}...]}` |
| S → C (to publisher) | `ceCoopBoardError` | `{err='too_large'\|'bad_request'\|...}` |
| C → S | `ceCoopBoardClaim` | `{boardId}` |
| S → C (to claimer) | `ceCoopClaimResult` | `{boardId, ok=true, job=<full job>}` or `{boardId, ok=false, err='gone'\|'taken'\|'expired'\|'bad_request'\|'too_large'}` |
| C → S | `ceCoopBoardClose` | `{boardId, outcome='delivered'\|'canceled'\|'failed'}` |
| S → all welcomed | `ceCoopBoard` | broadcast after any board change (publish, claim, close, expiry, join/leave) |

Server-internal BeamMP events registered by the plugin: `ceCoopHello`, `ceCoopBoardPublish`, `ceCoopBoardClaim`, `ceCoopBoardClose`, `onPlayerDisconnect`, and the timer event `ceCoopSweep`.

Board state on the server: `{schema=1, serverId, rev, seq, offers=[offer...]}`. Each offer: `{boardId, kind, convoyable, summary, job, publishedBy, publishedByName, state='open'|'claimed', claimedBy?, claimedByName?, claimedAt?, publishedAt, expiresAt}`. Summary views sent in broadcasts never include the full `job`; only a successful claim result carries `job` to the claimer. `playerKey` is a small non-cryptographic hex hash of `name|ip` (used to tell publishers/claimers apart, not for security).

Board rules (server, pure functions in `main.lua`):

- A publisher's open/claimed offers are replaced atomically on each publish; at most `maxOffersPerPublisher` descriptors per publish, and encoded publish payload larger than `maxPublishBytes` is rejected (`too_large`).
- A claim on an open, unexpired offer succeeds once; retries by the same claimer are idempotent and return the same job.
- `canceled` reopens the offer with a refreshed TTL; `delivered`/`failed` removes it; closing an unknown `boardId` is a no-op; closing someone else's offer is refused (`not_yours`).
- Expired open offers are removed by the sweep; claimed offers whose claimer has been offline for at least `claimOfflineTtlSeconds` are removed too.
- Persistence writes `state.tmp`, keeps the previous state as `state.bak`, then renames temp over main; loads fall back to `.bak` and start empty if both are unusable/corrupt.

## Server config keys and defaults

At the top of `coop/server/CargoEarthCoop/main.lua` (`CE.config`):

| Key | Default | Meaning |
|---|---|---|
| `proto` | `1` | Protocol version; must match the client's `coop.PROTO`. |
| `addon` | `'0.15.0-coop.1'` | Accepted client mod version. |
| `offerTtlSeconds` | `600` | How long an open offer stays on the board. |
| `claimOfflineTtlSeconds` | `1800` | How long a claimed job survives after its claimer disconnects. |
| `sweepIntervalMs` | `5000` | Timer interval for expiry/offline sweeps. |
| `maxOffersPerPublisher` | `30` | Max offers accepted in one publish request. |
| `maxPublishBytes` | `65536` | Max encoded publish payload size. |
| `stateFile` | `'Resources/Server/CargoEarthCoop/data/state.json'` | State file path relative to the server working directory. |

## Running the tests

```powershell
npm install
npm test
```

The suite runs in Node with fengari (Lua 5.3 in JS) plus Node-side checks. Co-op-specific tests:

- `tests/coop-server.lua` — server pure ops (publish validation, claim races/idempotency, close/reopen/remove, expiry/offline sweep) and runtime/persistence (atomic save, `.bak` fallback, corrupt state handling, loopback wiring).
- `tests/coop-client.lua` — client protocol helpers (`sanitize` drops functions/cycles/non-finite values, offer descriptor for courier/trucking, claimed-job copy) and session lifecycle (no-op without BeamMP, handshake and retry, refused/outdated status, board revision gating, publish cadence, claim injection via `core.takeJob`, claim failure closes the offer, single close per job, expired job reconciliation, phone state projection).
- `tests/run.cjs` — source-hook assertions that `core.lua` wires co-op lifecycle, job-end hooks (deliver/cancel/fail) and phone state/actions.
- `tests/phone.cjs` — phone template/action assertions for the co-op card (`s.coop`, **Take**, **Refresh offers**, status messages).

## Known phase-1 limitations and open in-game items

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
- Convoy mode, shared route objectives, taxi/bus/coach/tow sharing, automatic packaging/install, and a two-client acceptance run are planned for phases 2–4.
- Personal-to-personal used-car selling to another player is not part of v1; the stock buy-damaged → repair → resell loop in the personal career is unchanged and works in co-op.
- Compatibility: tested in Node/fengari; Lua bitwise ops were avoided on the client path for fengari 0.1.5.
