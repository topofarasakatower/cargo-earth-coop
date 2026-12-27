# Cargo Earth Co-op — Shared Dispatch Board & Convoys Design

Date: 2026-12-26 (revision 2)
Status: Proposed — awaiting approval
Base: `themazzy/cargo-earth` @ `027924d` (v0.14.0, MIT, Copyright 2026 themazzy)
Supersedes the earlier shared-wallet/shared-garage draft: the player wants **personal**
money, progress, fees, garage and company, and **shared jobs/convoys/agency-board** only.

## 1. Intent and why

Two friends run their own BeamMP server with the BeamNG.Earth server package and want to play
Cargo Earth together. What they want:

- Every player keeps their own career: own money and ledger, own expenses/fines/fuel/insurance,
  own rank/progress/stats, own garage/cars/trailers, own home and firm, own helper. Nothing
  here is shared or synced; single-player Cargo Earth stays exactly as it is.
- Work is shared through a common **dispatch board / employment agency**: a board where offers
  of all kinds appear — taxi rides, heavy freight, cargo for a small car, etc. — and either
  player can take them. One player taking a job shows it as taken to the other.
- **Convoys**: one player takes a job; the other can join that job and the two drive their own
  loads together to the same destination. Each is paid into their own wallet.
- "Work for one company" is realised as that shared agency/dispatch board (no separate
  server-side player-owned company in v1). A real shared company object can be added later.

This is a much smaller change than sharing a career: the server holds only coordination state
(offers, claims, convoys, presence). All game rules, payouts, wallets, vehicles and saves stay
in the existing client mod.

## 2. What exists today (facts the design rests on)

- Cargo Earth is a client Lua mod (~60 modules; `core.lua` 416 KB, 260 `M.*` functions) plus a
  local Python helper (`127.0.0.1:47821`, installed per player by `CargoEarthSetup`).
  Phone UI (`ui/modules/apps/CargoEarthPhone/app.js`) polls `cargoEarth_core.phoneState()` ~4×/s
  and sends actions via `cargoEarth_core.phoneAction(name, orderId)`; menu panels use their own
  `*State()`/`*Do()` pairs. Phone offers are generated client-side (`core.lua` `generate()`)
  from the helper index around the player; `takeJob`/`take` turns an offer into the active
  job; settlement pays into the local career wallet (`economy.lua` ledger).
- Job flows: courier (food orders, any car), trucking/freight (trailers, tiers, ADR, special
  heavy haul), taxi, bus, coach, towing, parcel/food deliveries, company-contract employment
  shifts (`employment.lua`), firm (own company), home, garage, dealer, insurance, fuel, etc.
  Each mode has its own state and accept path in `core.lua` (`takeJob`, `taxiState/taxiTick`,
  `busState/busSelect`, `coachState`, `towOptions/towTo`, `M.take` …).
- Career saves: `/settings/cargoEarth/*.json` (`saves.lua`, `persistence.lua`); the active job
  is already saved in the local career (`c.orders`, `currentOrderId`, `c.job` legacy), so
  leaving and resuming a job works locally today.
- BeamNG.Earth `beamngEarth_api` has no multiplayer/session functions; its server package
  (`Resources/Server/BeamNGEarth/main.lua`) shows the server-plugin environment: BeamMP plugin
  Lua 5.3, `MP.RegisterEvent(event, globalHandlerName)` with handlers `(pid, data)`,
  `MP.TriggerClientEvent(pid|-1, event, jsonString)`, `MP.CreateEventTimer`,
  `MP.GetPlayers`, `MP.GetPlayerName`, `MP.GetPlayerIdentifiers`, `MP.SendChatMessage`,
  `io.open`, and BeamMP's `Util.JsonEncode` / `Util.JsonDecode`. Earth distributes client
  mods from the server's `Resources/Client/*.zip`.
- BeamMP client Lua: `TriggerServerEvent(name, string)`, `AddEventHandler(name, fn)`,
  `RemoveEventHandler` while connected. Mods served from the server's `Resources/Client` load
  on joining; locally installed original Cargo Earth must not run at the same time as the
  patched copy.
- Tests: `npm test` = `node tests/run.cjs` uses fengari (Lua 5.3 in Node) to compile all
  extension Lua and run rule tests; `tests/phone.cjs` tests the JS phone. Node exists; no
  standalone Lua binary.

## 3. Goals, non-goals, anti-goals

Goals
- G1 Personal careers untouched: money, ledger, fees/fines/fuel/repair/upkeep, insurance,
  garage, cars, trailers, home, firm, progress/rank/rating/stats/history, helper and options
  stay local in the stock save format. Single-player behaves byte-for-byte like stock.
- G2 Shared dispatch board with offers of all job types (initial: courier/small-car cargo,
  trucking/freight incl. heavy haul, taxi), showing who published, requirements/summary, and
  who took what; offers are claimed atomically (one taker).
- G3 Convoy: a taken cargo job is joinable by other online players until the leader finishes;
  every member gets their own matching job to the same destination and is paid personally on
  their own delivery. The phone shows the convoy members and their status.
- G4 Server coordination only: no shared money, no shared progress, no shared garage, no locks
  on economy, no migration of personal saves. Ring updates never touch personal saves.
- G5 Mod still works fully without the plugin/on other servers (stock single-player) and
  reports clearly when the co-op plugin is missing or incompatible.
- G6 **The complete career stays available to every player** (player requirement): car
  purchases, repairs, resale/car-flipping profit (dealer and used market), garage, trailers,
  home, firm, employment, taxi, heavy freight, small-car cargo and every other stock career
  function remain fully usable while playing co-op. The co-op layer adds shared jobs/convoys
  and removes nothing; every stock career activity keeps working in the player's own career.
  (Player-to-player car trading is not part of v1 unless requested; see §14.)

Non-goals (v1)
- No shared wallet/progress/assets/firm; no player-founded shared company object; no shared
  treasury, no taxes between players. "One company" = the shared agency board.
- No shared NPC company reputation; each player's own companies/reputation stay personal.
- No real-time vehicle position sync (BeamMP already replicates vehicles), no voice/chat
  system, no shared helper/server-side job generation.
- No anti-cheat: friends' server; the server validates message shape, caps and claim/convoy
  state, but does not verify how a job was driven or whether pay was correct.
- No import/merge of single-player careers (not needed: careers stay local and stock).
- Convoy is not a sharing of one cargo/payment: each member carries their own load and is
  paid independently; no dependency that one waits for the other to get paid.
- Bus/coach/tow/company-shift board adapters are phase 2 after the initial three job kinds.

Anti-goals (would make this a failure)
- Any server event that changes another player's money, progress, garage or save.
- Two players claiming the same offer, or a convoy job being injected with an id/payment id
  that collides with the claimer's own career data.
- Single-player regressions, changed save format, or a board that breaks when the plugin is
  absent or outdated.

## 4. Shared vs personal

Personal (client-local, stock):
- everything in `S.career` and local saves: money, accounts, all expenses, garage, dealer,
  used-car buying/repairing/reselling (car flipping for profit), home, firm, employment,
  progress/rating/records/companies, trailers, insurance, options, today, active job
  progress; helper data; UI prefs. All stock career panels and profit activities keep working
  while connected to the co-op server — the mod only adds the board/convoy layer on top.

Shared (server plugin state, persisted on the host):
- Offers on the dispatch board: payload, display summary, publisher, state (`open`/`claimed`),
  claimer, convoy id if any, timestamps, expiry.
- Convoys: id, kind, leader, members with statuses (`joined`, `delivered`, `canceled`,
  `offline`), base job payload, join-open flag, timestamps, max size.
- Presence: online players (from BeamMP itself, plus published names).
- No money, no careers, no owned assets.

Personal career saves remain the single source for a player's own progress; the server never
stores or rewrites them.

## 5. Architecture

```
 Player A client (patched Cargo Earth)                 Player B client (same)
 ┌──────────────────────────────────────┐              ┌───────────────────────────────┐
 │ stock rules, stock local save         │              │ same                          │
 │ cargoEarth/coop.lua                   │              │                               │
 │  handshake · board publish/claim/close│              │                               │
 │  job injection/adapters · convoys     │              │                               │
 │  phone board & convoy UI state        │              │                               │
 └───────────────┬──────────────────────┘              └───────────────┬───────────────┘
                 │ BeamMP events (JSON strings)                         │
                 ▼                                                      ▼
 ┌──────────────────────────────────────────────────────────────────────────────────────┐
 │ BeamMP server plugin "CargoEarthCoop" (Resources/Server/CargoEarthCoop)               │
 │  board + claims + convoys + presence + TTL sweep + config                             │
 │  data/state.json (atomic write; .bak fallback)                                        │
 │  runs alongside the BeamNGEarth plugin                                                │
 └──────────────────────────────────────────────────────────────────────────────────────┘
  Client mod: Resources/Client/cargo_earth_coop_<ver>.zip (fallback: manual install).
  Helper (Python, 127.0.0.1:47821) stays local per player. Career saves stay local stock.
```

Code homes (fork of themazzy/cargo-earth):
- `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` — client session, adapter, board,
  convoy, offer->job injection, phone state additions.
- `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop/` — optional split: `protocol.lua`,
  `board.lua`, `convoy.lua`, `adapters.lua` (per job kind), pure where possible for tests.
- Hooks in existing files (kept explicit and small):
  - `core.lua`: handshake hooks on extension load / world ready; offer generation hook in
    `generate()` and mode offer paths to publish; `phoneState()` adds co-op board/convoy data;
    `phoneAction()`/panel `*Do` intercepts `coopTake`, `coopJoinConvoy`, `coopLeaveConvoy`,
    `coopClose`; job-injection entry points per mode; settlement/cancel/fail hooks to notify
    the board/convoy; `onClientEndMission`/extension unload cleanup.
  - `economy.lua` is not changed (personal payouts unchanged).
  - `persistence.lua` / `saves.lua` are not changed except tolerating the extra `job.coop`
    metadata (plain table in existing job payload, no schema change needed).
  - phone UI `app.js` + CSS/HTML templates: board list, convoy labels/card, Take/Join buttons.
- `coop/server/CargoEarthCoop/main.lua` (MP wiring, global handlers like Earth's plugin),
  `state.lua` (pure board/convoy logic), `store.lua` (files + injected IO), `config.lua`.
- `coop/build.ps1`/Node script: packs patched client zip to `dist/` and assembles the server
  bundle (`Resources/Server/CargoEarthCoop/`, `Resources/Client/…`, README).
- `coop/README.md`: host and player install, reset, version notes.
- Tests: `tests/coop-server.cjs`/`.lua`, `tests/coop-client.cjs`/`.lua`, loopback; existing
  `npm test` stays green.

## 6. Protocol and authority

Events are JSON strings over BeamMP; names prefixed `ceCoop`. The server is the only authority
for board and convoy state; BeamMP delivers server event handlers one at a time (Lua single
thread), so claim/join checks in a handler are atomic.

### 6.1 Handshake and identity

- On BeamMP + BeamNG.Earth world ready, the client sends `ceCoopHello {proto=1,
  addon='0.15.0-coop.1', name}`.
- Server checks protocol/addon compatibility; on mismatch or no plugin the client disables
  co-op silently to single-player (phone shows a short "Co-op unavailable/outdated" notice
  only when BeamMP is present). No error loop.
- Server answers `ceCoopWelcome {proto, rev, serverId, playerKey, config, board, convoys,
  online}`. `playerKey` is a stable identity derived from `MP.GetPlayerIdentifiers` (strongest
  stable id; fallback name+ip). Online names from `MP.GetPlayerName`. Presence broadcasts on
  join/leave as `ceCoopOnline {players}`.
- Config: `offerTtlSeconds` (default 600), `claimOfflineTtlSeconds` (default 1800),
  `convoyTtlSeconds` (default 7200), `maxOffersPerPublisher` (default 30),
  `maxConvoySize` (default 4), `maxConvoys` etc. Defaults in `config.lua`, optional
  `config.json` next to the plugin.

### 6.2 Board events (client -> server -> clients)

- `ceCoopBoardPublish {offers=[offerDescriptor…]}` — replaces that player's previous
  unclaimed/unclaimed-by-others open offers with this batch (a player cannot withdraw an
  offer someone else already claimed; their claimed offers stay until closed). Server assigns
  unique `boardId`s, sets `publishedBy/publishedByName`, validates each descriptor, caps the
  count and size, and broadcasts `ceCoopBoard {offers, convoys}`.
- `ceCoopBoardClaim {boardId}` — server, atomically: offer exists, `state == 'open'`, not
  expired → `state='claimed'`, `claimedBy=playerKey`, `claimedAt=now`; if `convoyable`, opens a
  convoy with the claimer as leader/member. Reply `ceCoopClaimResult {boardId, ok, job}` only
  to the requester, and broadcast the board. Failure reasons: `gone`, `taken`, `expired`,
  `full`. Losers see refreshed board and a message.
- `ceCoopBoardClose {boardId, outcome}` — sent by the claimer when the local job is delivered,
  canceled, failed or expired; idempotent. With `outcome='canceled'` before pickup the server
  may re-open the offer as unclaimed (v1: reopen for `outcome='canceled'`, keep TTL; close for
  `delivered`/`failed`/expired). The claimer's own open unclaimed entries are replaced on the
  next publish anyway.
- `ceCoopBoard {offers, convoys}` — broadcast after any change; clients replace their board
  projection and the phone re-renders. `rev` guards against out-of-order application.
- TTL sweep timer removes expired unclaimed offers, releases/removes claims of players offline
  beyond `claimOfflineTtlSeconds`, and closes convoys past `convoyTtlSeconds`.

### 6.3 Offer descriptor and job injection

Each board offer is a self-contained descriptor:

```
{ kind = 'courier'|'trucking'|'taxi'|'bus'|'coach'|'tow'|'special'|…,
  convoyable = true|false,
  summary = { title, cargoLabel, from = {lat, lon, name}, to = {lat, lon, name},
              pay, distanceKm, requirements = 'any car'|'van'|'rigid'|'semi'|'taxi'|… },
  job = <the mode's existing job/offer table, exactly what the mode's local take path accepts> }
```

- Offers are produced by the client from its own local rules and helper data:
  - Courier/food: existing `S.offers` entries (job payload).
  - Trucking/freight (including special heavy haul/tow variants): existing trucking offer jobs.
  - Taxi: taxi offer descriptor (pickup/destination, people, pay) mapped to the existing taxi
    accept path.
  - Later kinds (phase 2): bus line, coach route, tow, company-contract shift: per-mode
    adapter extracts the descriptor from the local selection and injects it on claim.
- The **claimer's client** validates before/while claiming that its own career/mode/vehicle
  can run the job (e.g., heavy freight needs the right truck/trailer; taxi needs taxi mode).
  The server does not validate gameplay requirements; the board shows `requirements` so
  players know what to bring. If validation fails after claim, the client immediately sends
  `ceCoopBoardClose {outcome='failed', reason}` and shows the mod's normal hint.
- **Injection** is a per-kind adapter in `coop/adapters.lua`: given the claimed `job`, it sets
  up the local active job the same way the stock mode's accept path does (`takeJob(job)` for
  courier/trucking; taxi/bus/coach/tow equivalents), without requiring a local offer object
  in `S.offers`. The injected job gets a fresh local job id/payment id where the stock flow
  needs one, is stored in the ordinary local career save (existing `S.job`/`S.orders`), and
  carries `job.coop = {boardId, convoyId}` metadata so completion/cancel hooks and rejoin
  reconciliation can find it. Payout, expenses, insurance and stats stay 100% local.
- When the local job settles, fails or is canceled while connected, the coop hook sends
  `ceCoopBoardClose`/convoy status and clears the board projection. When the player is
  offline, their local job still saves/loads as stock; the server's TTL cleans up. On next
  join the client reconciles any `job.coop` metadata: no active job → mark delivered/canceled
  (if the convoy is still there); active job → mark `joined`/en route.
- Opening the Work/Jobs phone screen in co-op: clients publish a fresh batch from their local
  generation, and the screen lists the shared board (own + others' offers, each with publisher
  name, kind, summary, `Take`; claimed entries show "Taken by <name>" or are hidden per UI
  choice). Viewing distance is computed client-side from `summary.from/to` for display.

## 7. Convoys

- A convoy is created when a player claims an offer with `convoyable = true` (courier/trucking/
  freight/special/tow at launch; taxi is not convoyable; bus/coach optional later). The leader
  is its first member; `leaderJob` is the claimed job; convoy state is `joinOpen=true` until
  the leader's own job is delivered/canceled or the convoy TTL passes, and size < max.
- `ceCoopConvoyJoin {convoyId}` — any other online player can join while `joinOpen`,
  size < `maxConvoySize`, and their client confirms they have no active job that would block
  it (the local mod allows one active job; if busy the phone shows the normal message instead
  of sending). Server atomically adds member `{key, name, status='joined', joinedAt}` and
  replies `ceCoopConvoyJob {convoyId, job}` — a **copy of the leader's job payload** (same
  pickup, delivery, cargo, pay) with the joiner's own fresh local job id assigned on
  injection. Each member hauls and delivers their own load to the same destination and is
  paid into their own wallet by their own local settlement. No money or job state is shared.
- Status: when a member's injected job settles locally → client sends
  `ceCoopConvoyUpdate {convoyId, status='delivered'}`; cancel/fail → `status='canceled'`;
  disconnect → server marks `offline` and after `claimOfflineTtlSeconds` counts as canceled;
  rejoin reconcile sets `joined` again. Broadcast `ceCoopConvoys` (part of `ceCoopBoard`).
- Closing: the convoy closes when every member is `delivered`/`canceled`, or when the leader
  cancels (then `joinOpen=false`; remaining members keep their local jobs and their status
  keeps being tracked until they finish/cancel or TTL), or on `convoyTtlSeconds`. Closing
  removes it from the board/convoy list; remaining local jobs still pay out normally.
- Phone UI: board section "Konvojai / Vykstantys reisai" lists active convoys (title, route,
  leader, member names + statuses, `Join` button when allowed, `T` if already member); member
  sees its convoy card with each member's delivered mark. No new key bindings; optional chat
  notice via `MP.SendChatMessage` on join/close (config `announce=true`).
- Joining does not teleport anyone. The joiner's game starts the injected job from their own
  position; GPS/route to pickup and destination works through the existing job UI. Member
  requirements (vehicle class) are shown in the summary.

## 8. What is explicitly NOT shared

- No wallet/ledger/fees/fines/income sync, no shared bank, no shared company treasury.
- No shared garage, vehicle ownership, parts, trailers, home, firm, progress, rating, stats,
  companies or licenses. Each player's own Cargo Earth rules and saves manage them.
- No server-side job generation, no helper changes, no player position sync beyond BeamMP.
- No shared NPC company reputation in v1; a future shared player-owned company can be added
  as a new server object referencing the same board (out of scope here).

## 9. Persistence, recovery and versioning

Server:
- `Resources/Server/CargoEarthCoop/data/state.json`: `{schema, serverId, rev, seq, offers,
  convoys, claims, savedAt}`. Atomic write after each change: temp file → rotate current to
  `.bak` → rename temp (Windows-safe replace with backup fallback). Load on start, fallback
  `.bak`, validate; on failure log clearly and start with empty board/convoy state
  (board/convoy state is coordination only; personal careers are unaffected).
- TTL sweep timer sets state changes and broadcasts; locks/presence are in-memory only.
- Because personal progress never lives on the server, a server wipe or schema change only
  loses open offers/convoy coordination, never a player's money, cars or rank. `schema` is
  versioned; incompatible board/convoy schema resets coordination state on upgrade (logged).
  Personal careers survive all mod/server updates automatically since they are stock local
  saves.

Clients:
- Stock local career saves unchanged; no co-op slice or extra save files. Only the optional
  `job.coop` table inside the active job persists in the career save.
- Leaving the server or a missing/outdated plugin returns to stock single-player; an active
  co-op job stays in the local career and can be finished like any local job (server TTL
  cleans its entry).

## 10. UI changes (minimal, existing phone)

- Work/Jobs screen in co-op: shared board list (publisher, kind, cargo/route/pay summary,
  requirements, Take; claimed-by labels) and active convoys list (members, statuses, Join).
  Offers refresh when the player regenerates offers as today.
- A small co-op status line/card: connected to co-op server, online players; clear
  "single-player / co-op unavailable (outdated)" notice when relevant.
- Existing active-job phone screen unchanged while driving; optional convoy status card on it.
- No changes to garage/dealer/finance/company panels (they stay personal, driven by the
  local career).

## 11. Packaging and install

- Deliverable: `cargo-earth-coop` server bundle. Host: BeamMP server + BeamNG.Earth server
  package + `Resources/Server/CargoEarthCoop/` + `Resources/Client/cargo_earth_coop_<ver>.zip`
  (or the install script). Each player: BeamNG.Earth app (matching server version), BeamMP,
  helper via stock `CargoEarthSetup`, and the patched Cargo Earth client mod (auto-loaded from
  server's `Resources/Client`; documented manual fallback: disable/remove the original
  `cargo_earth` mod zip, install the patched zip). Never load both copies.
- Patched mod version `0.15.0-coop.1`, protocol `1`; README documents updating server+clients
  together. MIT notice preserved; fork is clearly documented as a modified Cargo Earth.
- Without BeamMP/plugin the same zip behaves as stock Cargo Earth.

## 12. Phases (each ends playable and testable)

1. **Foundation + shared board (courier, trucking/freight)**: fork; server plugin with
   handshake, offers, atomic claim, close, presence, TTL, persistence; client `coop.lua` +
   `coop/` modules; publish on offer refresh; phone board UI; take + inject via existing
   `takeJob`; close on settle/cancel; single-player fallback; tests. Both players already see
   and take each other's courier/freight jobs — the core "shared agency" works.
2. **Convoys**: convoy creation on claim, join → cloned job injection, member status
   tracking, phone convoy list/status, rejoin reconciliation, TTL, optional chat announce;
   tests for join/close/races/expiry.
3. **All job kinds**: taxi adapter on the board; then bus, coach, tow, special/heavy offers
   and company-contract shifts as adapters (publish/claim/inject where meaningful); per-kind
   requirement labels; convoyable flags per kind (taxi not joinable).
4. **Packaging and hardening**: build script, server bundle zip, README host/player steps,
   version refusal UX, payload caps/chunking if Earth-sized payloads approach BeamMP event
   limits, manual two-client acceptance checklist on a local Earth server (claim, convoy,
   cancel, disconnect/rejoin, server restart, stock server fallback).

Size: a project of weeks, not one evening; phases 1–2 deliver shared jobs + convoys for
courier/freight; phase 3 broadens the agency to taxi and the remaining job modes.

## 13. Testing

- Existing `npm test` stays green (syntax compile, rule tests, phone JS tests).
- Server pure logic (fengari, fake MP/Util, injected store): descriptor validation, publish
  replace/caps, atomic claim, claim race, close/reopen, TTL sweep (unclaimed, offline claims,
  convoy TTL), convoy join/size/status/close, persistence round-trip + `.bak` fallback,
  schema reset, malformed/unknown event rejection.
- Client (`coop/` pure parts + adapter with stubs): descriptor building for courier, trucking,
  taxi; injection creates the correct local job state and unique ids without touching local
  offers; `job.coop` metadata round-trips through the stock save; settlement/cancel hooks fire
  close/status exactly once; single-player mode is a strict no-op; rejoin reconciliation.
- Loopback: two fake clients through server handlers — publish from A, claim by B, race both
  claim one offer, A claims convoyable job + B joins → both get equivalent jobs, both
  deliver/one cancels, leader cancels, disconnect/rejoin, expiry, server restart; assert
  board/convoy convergence and that neither client's personal state/payouts are touched by
  the other's actions.
- UI: extend `tests/phone.cjs` where practical for board/convoy fields and labels.
- Manual acceptance with two BeamMP clients on a local BeamNG.Earth server (recorded
  checklist for the host): join, stock single-player fallback without plugin, shared board
  take, convoy join + both deliver, cancel, disconnect/rejoin, restart, update/version
  refusal.

## 14. Risks / assumptions for the builder

- Career completeness: the co-op mode must be a strict superset of stock single-player —
  the phone's Menu (Garage, Dealer/used market, Home, Companies, Finances, Firm, Settings)
  and all buy → repair → resell/profit flows keep working with the plugin loaded. Acceptance
  explicitly includes buying a damaged car, repairing it and reselling it for a profit in
  co-op mode, on both clients.
- Player-to-player used-car market (selling a repaired car to the friend) is a possible
  later feature, not required by v1: it needs an escrow/trade op (seller lists the car
  snapshot, buyer's client deducts its own personal money, seller's client credits its own
  personal money and removes the car, buyer's client adds it) with trade states and
  idempotent trade ids; it is trust-based and touches personal wallets only through explicit
  player-confirmed trades. Add only if the player asks for it; the core doesn't depend on it.

- BeamMP server-delivered client mods: Earth already uses `Resources/Client`; documented manual
  install remains the fallback without changing the design.
- BeamMP event payload limits: heavy job payloads or full board broadcasts may need per-item
  sends/chunking if they approach the event size limit (Earth chunks its share data); board
  broadcasts should send summaries + fetch full job payload on claim if needed.
- Stable `playerKey` source in `MP.GetPlayerIdentifiers` varies; strongest available id,
  fallback name+ip; if identity changes, old claims/convoys expire by timeout.
- Per-mode injection paths differ (courier/trucking `takeJob` vs taxi/bus/coach/tow state
  machines). Each adapter must be tested; requirements/eligibility checks happen on the
  claimer's client. Injected jobs must not depend on `S.offers`/helper entries that the
  claimer's own game does not have (all data must be in the job payload, or fetched through
  the claimer's own helper via existing code paths).
- Some modes may hold extra per-mode offer state (taxi fare data, bus line objects, coach
  route lists); the payload/summary must carry everything the claimer needs. If a kind turns
  out not to be self-contained, it stays personal until an adapter is designed (taxi first
  among the remaining kinds).
- `job.coop` inside the local save must pass the existing `persistence.lua` validation
  untouched (unknown fields are allowed) or be stripped before saving and reattached via a
  local sidecar keyed by job/payment id; builder verifies and picks the simplest safe path.
- The server is trusted-friends grade; no anti-cheat, no economy validation.
- All of the above are engineering details that do not change the player experience.
