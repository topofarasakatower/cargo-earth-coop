# Cargo Earth Co-op — Phase 2 (Convoys) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let another online player join a convoyable job someone already claimed on the shared board: both haul their own copy of the same job to the same destination, are paid into their own wallets, and see each other's convoy status on the phone.

**Architecture:** Phase 2 extends the phase-1 single-file BeamMP plugin (`coop/server/CargoEarthCoop/main.lua`) with a `convoys` list in the same state file and two new events (`ceCoopConvoyJoin`, `ceCoopConvoyUpdate`). Claiming a `convoyable` offer now also opens a convoy whose `leaderJob` is the claimed job; a joiner receives a copy of that job and injects it through the existing `M.takeJob`. The client module (`coop.lua`) gains convoy handlers, a `joinConvoy` action, convoy status projection for the phone and a second job-end notification path. Personal careers, wallets, saves and payouts stay untouched (only `job.coop` metadata on the active job grows a `convoyId` field). Without BeamMP or the plugin everything remains a strict no-op.

**Tech Stack:** Lua 5.3 (server plugin), BeamNG Lua + Cargo Earth modules (client), fengari 0.1.5 in Node (tests), plain JS phone UI (`mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`), BeamMP `MP.*` / `TriggerServerEvent` / `AddEventHandler`, BeamNG `jsonEncode` / `jsonDecode`.

**Spec:** `docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md` (revision 2, approved). Phase 2 covers spec §6.2 (convoy fields in board messages, convoy events), §6.3 (`job.coop = {boardId, convoyId}` metadata, rejoin reconcile), §7 (Convoys), §9 (persistence of convoys), §10 (phone convoy list/status), §12 phase 2, §13 (convoy join/close/races/expiry, loopback). Phase 1 plan: `docs/superpowers/plans/2026-12-27-cargo-earth-coop-phase1.md`. Phase 2 starts from branch `coop-phase1` HEAD `a14ae93`; create branch `coop-phase2` from it (or stay on it if the executor is already there).

## Global Constraints

- Patched mod version stays `0.15.0-coop.1`, protocol `proto = 1`; server config `addon = '0.15.0-coop.1'`. Phase-2 changes are additive (new optional fields and new events), so a phase-1 client still works against a phase-2 server and vice versa.
- Personal career is untouched: no changes to money, ledger, expenses, garage, home, firm, vehicles, progress, saves format, or any stock rule. The only new data in a personal save is the optional `job.coop.convoyId` inside the existing `job.coop` table on an active job.
- No product behavior changes in single-player or on servers without the plugin: the client strictly no-ops when BeamMP globals are absent or the handshake is refused/unanswered.
- Server plugin uses only BeamMP-provided globals (`MP.*`, `Util.JsonEncode/JsonDecode`), standard Lua 5.3, and `io`/`os`; no BeamNG-only APIs. The server plugin stays one file (`coop/server/CargoEarthCoop/main.lua`).
- `core.lua` already has 199 top-level locals: never add another top-level `local` there. Use fields on `M` / existing tables or nested locals.
- Server state schema stays `1`; old phase-1 state files without `convoys`/`convoySeq` load cleanly (normalized to empty) and are never reset.
- All tests run through `npm test` (`node tests/run.cjs`) after `npm install`; the existing suite (including `tests/coop-server.lua`, `tests/coop-client.lua`, `tests/phone.cjs`) must stay green after every task.
- Do not share money/job state: every member's job copy is injected into their own career and settled by their own local rules.
- Tests are written in Lua for fengari 0.1.5: no 32-bit Lua bitwise operators (`&`, `|`, `~`, `<<`, `>>`); `%` and arithmetic are fine.

## Review Focus

1. A player with an active job (or a claim already pending) presses Join on a convoy → `joinConvoy` refuses locally with a normal message, sends nothing, adds no server membership and injects no second job.
2. Leader delivers/cancels while others are still joined → `joinOpen` becomes false (no new joins), remaining members keep their local jobs and statuses are still tracked until they finish/cancel or the convoy TTL passes; the leader's next offer publish must not remove the convoy or other members' tracking.
3. A joined member disconnects and reconnects before `claimOfflineTtlSeconds` → membership goes back to `joined` without a duplicate job; after the offline TTL → member counts as `canceled`, convoy may close, and the returning player's local job still pays normally.
4. Two players press Join for the last convoy slot (or two players claim the same offer) at the same time → exactly one succeeds, the other gets `full` / `taken`, and every client's board/convoy view converges.
5. Joining a convoy that has expired, already ended or vanished after a server restart → clear notice, pending flag cleared, no local job injected, no retry loop.
6. The joiner's vehicle/equipment cannot run the leader's job → injection failure immediately sends a `canceled` convoy update so other members are not left waiting; the joiner ends up with no job.
7. A joiner's job copy carries no `paymentId`/`startedAt`/`boardId` from the leader, and the joiner's job end sends only a convoy update (never `ceCoopBoardClose`, since the joiner does not own the offer); `job.coop` still round-trips through a stock save/load unchanged.
8. A convoy whose leader job payload is large or malformed is never injected blindly: `joinJob` validates points and sanitizes, and an invalid payload produces a notice + canceled update instead of a Lua error.

---

## File Structure

| File | Responsibility |
|---|---|
| `coop/server/CargoEarthCoop/main.lua` (modify) | Convoy config + state, pure convoy ops, convoy handling in claim/close/sweep, runtime handlers `onConvoyJoin`/`onConvoyUpdate`/`announce`, welcome/broadcast convoy views, event registration. |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua` (modify) | `claimJob(boardId, job, convoyId)` optional third argument; new `joinJob(convoyId, job)`. |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` (modify) | Convoy projection state, `ceCoopConvoyJob` handler, `joinConvoy`, convoy update in `onJobEnded`, `phoneState().convoys`, pending-convoy timeout, reset/reconcile. |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (modify) | `M.phoneAction` intercept for `coopJoinConvoy`. No other core changes (job-end hooks already call `M.coop.onJobEnded`). |
| `mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js` (modify) | Convoys section inside the existing co-op card (leader, route, members + statuses, Join, Joining..., no-convoys line). |
| `tests/coop-convoy.lua` (new) | Server pure convoy ops + runtime convoy events + client protocol + client session convoy tests. |
| `tests/coop-loopback.lua` (new) | Two fake clients through the real server runtime with an in-memory queue transport (claim race, convoy join, both deliver, one cancels, leader cancels, disconnect/rejoin, expiry, restart). |
| `tests/run.cjs` (modify) | Run the two new Lua test files after `tests/coop-client.lua` (reset `CARGO_EARTH_ROOT` before each); add source assertion for `coopJoinConvoy` in `core.lua`. |
| `tests/phone.cjs` (modify) | Template/action assertions for the convoys section. |
| `coop/README.md` (modify) | Convoy behaviour, new events/config, limitations. |

### Contract summary (all tasks use these exact names)

**Server config defaults (added to `CE.config`):** `convoyTtlSeconds = 7200`, `maxConvoySize = 4`, `maxConvoys = 32`, `announce = true`.

**Server state:** `{ schema=1, serverId, rev, seq, convoySeq=0, offers={...}, convoys={...} }`.
- Offer gains optional `convoyId` (string) when claiming opened a convoy; cleared when the offer is reopened by `close(..., 'canceled', ...)`.
- Convoy = `{ convoyId='c'..n, boardId=<leader's boardId>, kind=<offer.kind>, summary=<offer.summary>, leaderJob=<offer.job>, leaderKey, leaderName, joinOpen=<bool>, createdAt, expiresAt=createdAt+cfg.convoyTtlSeconds, members={ { key, name, status='joined'|'offline'|'delivered'|'canceled', joinedAt, updatedAt? } } }`. `members[1]` is the leader.

**Pure server ops (no MP/io; all take `now`, `cfg`):**
- `CE.newState(serverId)` → adds `convoySeq = 0`, `convoys = {}`.
- `CE.validState(st)` → also accepts missing `convoys`/`convoySeq`; runtime `boot` normalizes a loaded state with `st.convoys = st.convoys or {}` and `st.convoySeq = st.convoySeq or 0`.
- `CE.claim(st, key, name, boardId, now, cfg)` → `true, job, convoyId | nil` | `nil, err`. On a fresh claim of a `convoyable` offer, when `#st.convoys < cfg.maxConvoys`, creates a convoy (leader = claimer, `members[1].status='joined'`, convoy TTL), sets `offer.convoyId`, and returns the new `convoyId`. If the convoy cap is reached the claim still succeeds with `convoyId = nil`. Same-claimer retry returns `true, o.job, o.convoyId`.
- `CE.convoyView(st)` → array of `{ convoyId, boardId, kind, summary, leaderKey, leaderName, joinOpen, createdAt, expiresAt, members = { { key, name, status, joinedAt } } }` (no `leaderJob`).
- `CE.convoyJoin(st, key, name, convoyId, now, cfg)` → `true, leaderJob` | `nil, err` (`'gone'|'expired'|'closed'|'full'`). Already a member with status `joined` or `offline` → idempotent `true, leaderJob`; member with any other status → `nil, 'closed'`. New member gets `status='joined'`, `joinedAt=now`; bumps `rev`.
- `CE.convoyUpdate(st, key, convoyId, status, now, cfg)` → `true` | `nil, err` (`'bad_status'` unless `status` is `'delivered'` or `'canceled'`; `'not_yours'` when the key is not a member). Unknown `convoyId` → `true` (idempotent). Sets member `status`/`updatedAt`; leader `'canceled'` sets `joinOpen = false`; when every member is `delivered`/`canceled` the convoy is removed; bumps `rev`.
- `CE.close(st, key, boardId, outcome, now, cfg)` → existing results. New side effect: when the offer has a `convoyId` whose convoy is led by `key`, the leader's member status becomes `'delivered'` for `outcome='delivered'`, otherwise `'canceled'` and `joinOpen=false`; convoy removed when all members are done; `rev` bumped when the convoy changed.
- `CE.convoyDisconnect(st, key, now)` → marks that key's `joined` memberships `'offline'` (sets `updatedAt`), returns `changed:boolean` (bumps `rev` when changed).
- `CE.convoyReconnect(st, key, now)` → marks that key's `offline` memberships `'joined'`, returns `changed:boolean` (bumps `rev` when changed).
- `CE.sweep(st, now, cfg, offlineSince)` → existing offer sweep, plus per convoy: members with `status='offline'` whose `offlineSince[key]` is set and `now - offlineSince[key] >= cfg.claimOfflineTtlSeconds` become `'canceled'` (leader cancel sets `joinOpen=false`); convoy removed when all members are `delivered`/`canceled` or `now > expiresAt`; any change bumps `rev` and returns `changed=true`.

**Runtime / wiring:**
- `rt:onConvoyJoin(pid, data)` — needs session; `id = tostring(msg.convoyId or '')`; reply to `s.pid` only: `ceCoopConvoyJob {convoyId=id, ok=true, job=<leaderJob>}` on success or `{convoyId=id, ok=false, err=err}` on failure; on success persist + `announce` + broadcast.
- `rt:onConvoyUpdate(pid, data)` — needs session; `status = msg.status`; calls `CE.convoyUpdate`; if `rev` changed persist + announce ended convoys + broadcast; no per-request reply.
- `rt:announce(text)` — if `config.announce == true` and `type(mp.SendChatMessage) == 'function'` then `pcall(mp.SendChatMessage, -1, '[Cargo Earth] ' .. tostring(text))`; otherwise silent.
- Announce texts: convoy created → `'<leaderName> started a convoy: <summary.title>'`; joined → `'<name> joined the convoy: <summary.title>'`; convoy removed (close/update/sweep) → `'Convoy ended: <summary.title>'` (detect by snapshotting `convoyId -> title` before the op and announcing ids that disappeared).
- `ceCoopWelcome` adds `convoys = CE.convoyView(st)` and `config.convoyTtlSeconds`, `config.maxConvoySize`. `ceCoopBoard` gains `convoys = CE.convoyView(st)` (alongside `rev`, `board`, `online`). `ceCoopClaimResult` success gains `convoyId` when present.
- `rt:onHello`: after registering the session, if `CE.convoyReconnect(state, key, now)` changed anything → persist (welcome/broadcast follow anyway). `rt:onDisconnect`: when no other session shares the key, `CE.convoyDisconnect(state, key, now)`; if changed persist (broadcast follows).
- Globals `CE_onConvoyJoin(pid, data)`, `CE_onConvoyUpdate(pid, data)` delegating to `active`; `CE.install` registers `ceCoopConvoyJoin` → `CE_onConvoyJoin` and `ceCoopConvoyUpdate` → `CE_onConvoyUpdate`.

**Wire messages:**
- C→S `ceCoopConvoyJoin {convoyId}` → S→C requester `ceCoopConvoyJob {convoyId, ok=true, job}` or `{convoyId, ok=false, err='gone'|'expired'|'closed'|'full'|'bad_request'}`; on success also broadcast `ceCoopBoard`.
- C→S `ceCoopConvoyUpdate {convoyId, status='delivered'|'canceled'}` → broadcast `ceCoopBoard` when state changed.
- `ceCoopBoard {rev, board, convoys, online}`; `ceCoopWelcome {proto, serverId, playerKey, rev, board, convoys, online, config={offerTtlSeconds, maxOffersPerPublisher, convoyTtlSeconds, maxConvoySize}}`; `ceCoopClaimResult {boardId, ok=true, job, convoyId?}`.

**Client:**
- `coop_protocol.claimJob(boardId, job, convoyId)` → `copy.coop = { boardId = tostring(boardId) }` plus `convoyId = tostring(convoyId)` when `convoyId ~= nil`; id `..':coop:'..boardId`.
- `coop_protocol.joinJob(convoyId, job)` → nil on invalid job/points; sanitized copy with `coop = { convoyId = tostring(convoyId) }`, no `boardId`, no `paymentId`/`startedAt`; `id = tostring(copy.id or 'coop') .. ':convoy:' .. tostring(convoyId)`.
- `coop.joinConvoy(convoyId)` → bool. Refuses (`false`, sets notice `'Finish your active job first.'` when `S.job` is set) if not welcomed, a board claim is pending, a convoy join is pending, or `S.job` is set. Otherwise stores pending id/time, sends `ceCoopConvoyJoin {convoyId}`; a failed send clears pending and returns false.
- `coop.onJobEnded(job, outcome)`: if `job.coop.boardId` → `ceCoopBoardClose` once (dedupe key `'b:'..boardId`); if `job.coop.convoyId` and no `boardId` → `ceCoopConvoyUpdate {convoyId, status = outcome=='delivered' and 'delivered' or 'canceled'}` once (dedupe key `'v:'..convoyId`).
- `coop.phoneState()` adds `convoys` and `pendingConvoy`: each convoy `{ convoyId, kind, summary, leader = leaderName, leaderKey, isLeader = (leaderKey==playerKey), joinOpen, full = (#members >= maxConvoySize), members = {{name, key, status, mine}}, mine = <my status or nil>, pending, canJoin }` where `canJoin = (mine == nil and joinOpen == true and not full and not (S and S.job) and pendingConvoyId == nil and pendingBoardId == nil)`. Projection uses `cfg.maxConvoySize` from welcome (default 4).
- Handlers added in `ensureHandlers` (tag `'cargoEarthCoop'`): `ceCoopConvoyJob` → `onConvoyJob`. Pending convoy times out after 10 s like pending board claim (clears pending, notice `'No answer from server.'`). `dropSession`/`reset` clear convoys and pending convoy.
- `core.lua` `M.phoneAction` first lines gain `if a == 'coopJoinConvoy' then M.coop.joinConvoy(tostring(orderId or '')) return M.phoneState() end`.

---

### Task 1: Server convoy state, claim opens convoy, convoy view, convoy join

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Create: `tests/coop-convoy.lua`

**Interfaces:**
- Consumes: `CE.config`, `CE.newState`, `CE.claim`, `CE.publish` from phase 1.
- Produces: config keys `convoyTtlSeconds=7200`, `maxConvoySize=4`, `maxConvoys=32`, `announce=true`; state fields `convoySeq`, `convoys`; `CE.convoyView(st)`; `CE.convoyJoin(st, key, name, convoyId, now, cfg)` → `true, leaderJob` | `nil, err`; `CE.claim` returns `true, job, convoyId?`.

- [ ] **Step 1: Write the failing tests** in `tests/coop-convoy.lua`

Set up the same way as `tests/coop-server.lua`:
```lua
local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')
local cfg = { offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, maxOffersPerPublisher = 30,
  convoyTtlSeconds = 7200, maxConvoySize = 2, maxConvoys = 2 }
local function offer(i, convoyable)
  return { kind = 'courier', convoyable = convoyable ~= false,
    summary = { title = 'Order ' .. i, from = { lat = 50, lon = 14, name = 'A' }, to = { lat = 51, lon = 14.1, name = 'B' }, pay = 100 + i, distanceKm = 2 },
    job = { id = 'j' .. i, kind = 'food', pay = 100 + i, from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 51, 14.1 } } } }
end
```
Assert:
```lua
assert(CE.config.convoyTtlSeconds == 7200 and CE.config.maxConvoySize == 4 and CE.config.maxConvoys == 32 and CE.config.announce == true)
local st = CE.newState('srv')
assert(st.schema == 1 and st.convoySeq == 0 and #st.convoys == 0 and #st.offers == 0)
assert(CE.publish(st, 'kA', 'Alice', { offer(1), offer(2), offer(3, false) }, 1000, cfg))
local ok, job, cid = CE.claim(st, 'kB', 'Bob', '1', 1010, cfg)
assert(ok == true and job.id == 'j1' and cid == 'c1' and #st.convoys == 1)
local c = st.convoys[1]
assert(c.convoyId == 'c1' and c.boardId == '1' and c.kind == 'courier' and c.leaderKey == 'kB' and c.leaderName == 'Bob')
assert(c.leaderJob.id == 'j1' and c.joinOpen == true and c.createdAt == 1010 and c.expiresAt == 8210)
assert(#c.members == 1 and c.members[1].key == 'kB' and c.members[1].status == 'joined' and c.members[1].joinedAt == 1010)
-- same-claimer retry returns the same convoy id
local ok2, job2, cid2 = CE.claim(st, 'kB', 'Bob', '1', 1020, cfg)
assert(ok2 == true and job2.id == 'j1' and cid2 == 'c1' and #st.convoys == 1)
-- non-convoyable offer claims without a convoy
local ok3, _, cid3 = CE.claim(st, 'kA', 'Alice', '3', 1030, cfg)
assert(ok3 == true and cid3 == nil and #st.convoys == 1)
-- convoyView hides leaderJob and lists members
local v = CE.convoyView(st)
assert(#v == 1 and v[1].convoyId == 'c1' and v[1].leaderJob == nil and v[1].members[1].name == 'Bob' and v[1].joinOpen == true)
-- join by another player, maxConvoySize enforced, unknown/closed errors
local p2 = CE.newState('srv2'); CE.publish(p2, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, c2 = CE.claim(p2, 'kA', 'Alice', '1', 1000, cfg)
local j, lj = CE.convoyJoin(p2, 'kB', 'Bob', c2, 1010, cfg)
assert(j == true and lj.id == 'j1' and #p2.convoys[1].members == 2 and p2.convoys[1].members[2].status == 'joined')
assert(CE.convoyJoin(p2, 'kB', 'Bob', c2, 1020, cfg) == true)                      -- member retry is idempotent
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', c2, 1030, cfg)) == 'full')       -- maxConvoySize = 2
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', 'nope', 1030, cfg)) == 'gone')
assert(select(2, CE.convoyJoin(p2, 'kC', 'Cara', c2, 9000, cfg)) == 'expired' and #p2.convoys == 0) -- TTL 7200
-- maxConvoys caps convoy creation but the claim still succeeds
local m = CE.newState('srv3')
CE.publish(m, 'kA', 'Alice', { offer(1), offer(2), offer(3) }, 1000, cfg)
assert(select(3, CE.claim(m, 'kA', 'Alice', '1', 1000, cfg)) == 'c1')
assert(select(3, CE.claim(m, 'kA', 'Alice', '2', 1000, cfg)) == 'c2')
local okc, _, cidc = CE.claim(m, 'kA', 'Alice', '3', 1000, cfg)
assert(okc == true and cidc == nil and #m.convoys == 2)
print('coop-convoy task1 ok')
```
Add the file to `tests/run.cjs` right after the `tests/coop-client.lua` line: reset `CARGO_EARTH_ROOT` via `run(...)`, then `run(fs.readFileSync('tests/coop-convoy.lua', 'utf8'), 'tests/coop-convoy.lua')`.

- [ ] **Step 2: Run to verify it fails**

Run: `node tests/run.cjs` (or the fast single-file runner) — Expected: FAIL because `CE.convoyView` is nil / `cid` is nil.

- [ ] **Step 3: Implement in `coop/server/CargoEarthCoop/main.lua`**

Add the four config keys. Extend `CE.newState` with `convoySeq = 0, convoys = {}`. Add a local helper to find a convoy by `tostring(convoyId)` and to find a member by key. In `CE.claim`, after marking the offer claimed: if `o.convoyable` and `#st.convoys < cfg.maxConvoys`, increment `st.convoySeq`, create the convoy table exactly as in the contract (leader member `status='joined'`, `joinedAt=now`), set `o.convoyId = convoyId`; return `true, o.job, convoyId` (third value nil when no convoy). Same-claimer retry returns `true, o.job, o.convoyId`. Add `CE.convoyView` and `CE.convoyJoin` per the contract. Convoy expiry inside `convoyJoin` uses `now > c.expiresAt`, removes the convoy and bumps `rev` before returning `nil, 'expired'`.

- [ ] **Step 4: Run to verify it passes**

Run: `node tests/run.cjs` — Expected: `coop-convoy task1 ok` and the rest of the suite still green (phase-1 `coop-server.lua` assertions still pass since claim's first two return values are unchanged).

- [ ] **Step 5: Commit**

```bash
git add coop/server/CargoEarthCoop/main.lua tests/coop-convoy.lua tests/run.cjs
git commit -m "feat(coop): server convoy state, claim opens convoy, convoy join"
```

---

### Task 2: Convoy status, leader close sync, disconnect/reconnect, offline and TTL sweep

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Modify: `tests/coop-convoy.lua`

**Interfaces:**
- Consumes: Task 1 state/ops.
- Produces: `CE.convoyUpdate(st, key, convoyId, status, now, cfg)` → `true | nil, err`; extended `CE.close`; `CE.convoyDisconnect(st, key, now)` / `CE.convoyReconnect(st, key, now)` → `changed:boolean`; extended `CE.sweep`; extended `CE.validState`.

- [ ] **Step 1: Write the failing tests** appended to `tests/coop-convoy.lua` before its final print is moved down (keep one print per section; add `print('coop-convoy task2 ok')` at the end)

```lua
-- status updates and leader close sync
local s = CE.newState('s'); CE.publish(s, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
local _, _, cid = CE.claim(s, 'kA', 'Alice', '1', 1000, cfg)
CE.convoyJoin(s, 'kB', 'Bob', cid, 1010, cfg)
assert(CE.convoyUpdate(s, 'kA', 'Alice', cid, 'delivered', 1020, cfg) == true)
assert(s.convoys[1].joinOpen == true and s.convoys[1].members[1].status == 'delivered')
assert(select(2, CE.convoyUpdate(s, 'kC', 'Cara', cid, 'delivered', 1025, cfg)) == 'not_yours')
assert(select(2, CE.convoyUpdate(s, 'kB', 'Bob', cid, 'bogus', 1025, cfg)) == 'bad_status')
assert(CE.convoyUpdate(s, 'kB', 'Bob', cid, 'canceled', 1030, cfg) == true and #s.convoys == 0) -- all done -> removed
assert(CE.convoyUpdate(s, 'kB', 'Bob', cid, 'delivered', 1040, cfg) == true)                     -- unknown convoy is idempotent
-- leader cancels: joinOpen false, members keep being tracked; leader's next publish keeps the convoy
local l = CE.newState('l'); CE.publish(l, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
local _, _, lc = CE.claim(l, 'kA', 'Alice', '1', 1000, cfg)
CE.convoyJoin(l, 'kB', 'Bob', lc, 1010, cfg)
assert(CE.close(l, 'kA', '1', 'canceled', 1020, cfg) == true)
assert(l.convoys[1].joinOpen == false and l.convoys[1].members[1].status == 'canceled' and l.convoys[1].members[2].status == 'joined')
assert(select(2, CE.convoyJoin(l, 'kC', 'Cara', lc, 1030, cfg)) == 'closed')
CE.publish(l, 'kA', 'Alice', { offer(3) }, 1040, cfg)          -- reopened offer '1' was replaced by Alice's publish
assert(#l.convoys == 1 and l.convoys[1].members[2].key == 'kB')
-- leader delivers removes the offer and marks leader delivered; joiner's update then closes the convoy
local d = CE.newState('d'); CE.publish(d, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, dc = CE.claim(d, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(d, 'kB', 'Bob', dc, 1010, cfg)
assert(CE.close(d, 'kA', '1', 'delivered', 1020, cfg) == true)
assert(#d.offers == 0 and #d.convoys == 1 and d.convoys[1].members[1].status == 'delivered')
assert(CE.convoyUpdate(d, 'kB', dc, 'delivered', 1030, cfg) == true and #d.convoys == 0)
-- disconnect marks offline, reconnect restores joined
local o = CE.newState('o'); CE.publish(o, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, oc = CE.claim(o, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(o, 'kB', 'Bob', oc, 1010, cfg)
assert(CE.convoyDisconnect(o, 'kB', 1020) == true and o.convoys[1].members[2].status == 'offline')
assert(CE.convoyDisconnect(o, 'kB', 1030) == false)
assert(CE.convoyReconnect(o, 'kB', 1040) == true and o.convoys[1].members[2].status == 'joined')
-- sweep: offline beyond claimOfflineTtlSeconds counts as canceled and closes an all-done convoy
local w = CE.newState('w'); CE.publish(w, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, wc = CE.claim(w, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(w, 'kB', 'Bob', wc, 1010, cfg)
assert(CE.close(w, 'kA', '1', 'delivered', 1020, cfg) == true)
CE.convoyDisconnect(w, 'kB', 1030)
assert(CE.sweep(w, 1030 + 1799, cfg, { kB = 1030 }) == false and #w.convoys == 1)
assert(CE.sweep(w, 1030 + 1800, cfg, { kB = 1030 }) == true)
assert(#w.convoys == 0 and #w.offers == 0)
-- sweep: convoy TTL removes an active convoy even when members are online
local t = CE.newState('t'); CE.publish(t, 'kA', 'Alice', { offer(1) }, 1000, cfg)
CE.claim(t, 'kA', 'Alice', '1', 1000, cfg)
assert(CE.sweep(t, 1000 + 7200, cfg, {}) == false and CE.sweep(t, 1000 + 7201, cfg, {}) == true and #t.convoys == 0)
-- sweep: offline leader becomes canceled -> joinOpen false, joined member keeps convoy alive
local f = CE.newState('f'); CE.publish(f, 'kA', 'Alice', { offer(1) }, 1000, cfg)
local _, _, fc = CE.claim(f, 'kA', 'Alice', '1', 1000, cfg); CE.convoyJoin(f, 'kB', 'Bob', fc, 1010, cfg)
CE.convoyDisconnect(f, 'kA', 1020)
assert(CE.sweep(f, 1020 + 1800, cfg, { kA = 1020 }) == true)
assert(#f.convoys == 1 and f.convoys[1].joinOpen == false and f.convoys[1].members[1].status == 'canceled' and f.convoys[1].members[2].status == 'joined')
-- old phase-1 state without convoys/convoySeq validates
assert(CE.validState({ schema = 1, serverId = 'x', rev = 0, seq = 0, offers = {} }) == true)
print('coop-convoy task2 ok')
```

- [ ] **Step 2: Run to verify it fails**

Run the suite — Expected: FAIL because `CE.convoyUpdate` is nil.

- [ ] **Step 3: Implement in `coop/server/CargoEarthCoop/main.lua`**

Implement `CE.convoyUpdate`, `CE.convoyDisconnect`, `CE.convoyReconnect` per the contract. Extend `CE.close`: capture the offer's `convoyId` before reopening/removing; for `'canceled'` clear `o.convoyId`; then, if a convoy with that id exists and `c.leaderKey == key`, update the leader's member status (`'delivered'` stays `'delivered'`, anything else → `'canceled'` and `joinOpen=false`), remove the convoy when all members are `delivered`/`canceled`, bump `rev` when the convoy changed. Extend `CE.sweep` with the convoy pass described in the contract (offline → canceled after TTL, remove when all done or `now > c.expiresAt`; bump `rev` once per changed convoy; `changed=true`). Extend `CE.validState` to accept missing `convoys`/`convoySeq` (when present they must be table/number). Do not change `removeAt`/offer sweep semantics.

- [ ] **Step 4: Run to verify it passes**

Run: `node tests/run.cjs` — Expected: `coop-convoy task1 ok`, `coop-convoy task2 ok`, rest green.

- [ ] **Step 5: Commit**

```bash
git add coop/server/CargoEarthCoop/main.lua tests/coop-convoy.lua
git commit -m "feat(coop): server convoy status, close sync, offline and TTL sweep"
```

---

### Task 3: Server runtime and BeamMP event wiring for convoys

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Modify: `tests/coop-convoy.lua`

**Interfaces:**
- Consumes: Tasks 1–2 pure ops.
- Produces: `rt:onConvoyJoin(pid, data)`, `rt:onConvoyUpdate(pid, data)`, `rt:announce(text)`; globals `CE_onConvoyJoin`, `CE_onConvoyUpdate`; welcome/broadcast/claim-reply convoy fields; `boot` state normalization; install registrations.

- [ ] **Step 1: Write the failing tests** appended to `tests/coop-convoy.lua` (use the same fake MP/util/fs style as `tests/coop-server.lua`)

Fake server harness in this section:
```lua
local function memfs()
  local files = {}
  return { files = files, read = function(p) return files[p] end, write = function(p, s) files[p] = s; return true end,
    remove = function(p) files[p] = nil end, rename = function(a, b) if files[a] == nil then return false end files[b] = files[a]; files[a] = nil; return true end }
end
local sent, chats = {}, {}
local mp = { GetPlayerName = function(pid) return ({ [1] = 'Alice', [2] = 'Bob', [3] = 'Cara' })[pid] end,
  GetPlayerIdentifiers = function(pid) return { ip = '10.0.0.' .. tostring(pid) } end,
  TriggerClientEvent = function(pid, event, data) sent[#sent + 1] = { pid = pid, event = event, data = data } end,
  SendChatMessage = function(pid, text) chats[#chats + 1] = { pid = pid, text = text } end }
local util = { JsonEncode = function(t) return t end, JsonDecode = function(d) return d end }
local now = 1000
local rt = CE.newRuntime({ mp = mp, util = util, fs = memfs(), now = function() return now end, statePath = 'state.json', log = function() end })
rt:boot()
```
Assert:
```lua
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.1' })
rt:onBoardPublish(1, { offers = { offer(1) } })
sent = {}; chats = {}
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.1' })
local welcome
for _, m in ipairs(sent) do if m.event == 'ceCoopWelcome' and m.pid == 2 then welcome = m.data end end
assert(welcome and type(welcome.convoys) == 'table' and welcome.config.convoyTtlSeconds == 7200 and welcome.config.maxConvoySize == 4)
local bobKey = welcome.playerKey
-- claim reply carries convoyId; broadcast has convoys with no leaderJob; chat announce on create
sent = {}; chats = {}
rt:onBoardClaim(2, { boardId = '1' })
local claim, board
for _, m in ipairs(sent) do
  if m.event == 'ceCoopClaimResult' and m.pid == 2 then claim = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 1 then board = m.data end
end
assert(claim.ok == true and claim.convoyId == 'c1' and claim.job.id == 'j1')
assert(board.rev and board.board[1].state == 'claimed' and #board.convoys == 1 and board.convoys[1].leaderJob == nil)
assert(board.convoys[1].members[1].key == bobKey and board.convoys[1].members[1].status == 'joined')
assert(#chats == 1 and chats[1].pid == -1 and chats[1].text:find('started a convoy', 1, true))
-- Cara joins via runtime: reply ceCoopConvoyJob only to requester, broadcast to all, chat announce
sent = {}; chats = {}
rt:onConvoyJoin(1, { convoyId = 'c1' })
local cj, b1, b2 = nil, nil, nil
for _, m in ipairs(sent) do if m.event == 'ceCoopConvoyJob' and m.pid == 1 then cj = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 1 then b1 = m.data end
  if m.event == 'ceCoopBoard' and m.pid == 2 then b2 = m.data end end
assert(cj and cj.ok == true and cj.convoyId == 'c1' and cj.job.id == 'j1' and b1 and b2 and #b1.convoys[1].members == 2)
assert(#chats == 1 and chats[1].text:find('joined the convoy', 1, true))
-- join failure: full / gone / no session
sent = {}
rt:onConvoyJoin(1, { convoyId = 'c1' })               -- already member: idempotent success
assert(#sent >= 1 and sent[1].event == 'ceCoopConvoyJob' and sent[1].data.ok == true)
sent = {}
rt:onConvoyJoin(99, { convoyId = 'c1' })              -- unknown session: silence
assert(#sent == 0)
sent = {}
rt:onConvoyJoin(1, { convoyId = 'nope' })
assert(#sent >= 1 and sent[1].event == 'ceCoopConvoyJob' and sent[1].data.ok == false and sent[1].data.err == 'gone')
-- convoy update: no reply, broadcast; ending last member removes convoy and announces
sent = {}; chats = {}
rt:onConvoyUpdate(2, { convoyId = 'c1', status = 'delivered' })
assert(#sent >= 1 and sent[1].event == 'ceCoopBoard' and #sent[1].data.convoys == 1)
rt:onBoardClose(2, { boardId = '1', outcome = 'delivered' })   -- leader closes board offer -> convoy leader delivered
sent = {}
rt:onConvoyUpdate(1, { convoyId = 'c1', status = 'delivered' }) -- last member -> convoy removed
local removed
for _, m in ipairs(sent) do if m.event == 'ceCoopBoard' then removed = m.data end end
assert(removed and #removed.convoys == 0 and #chats >= 1 and chats[#chats].text:find('Convoy ended', 1, true))
-- disconnect marks member offline, reconnect restores joined, and reconnect persists
sent = {}
rt:onBoardPublish(2, { offers = { offer(2) } })
rt:onBoardClaim(2, { boardId = '2' })
local cid2; for _, m in ipairs(sent) do if m.event == 'ceCoopClaimResult' then cid2 = m.data.convoyId end end
rt:onConvoyJoin(1, { convoyId = cid2 })
rt:onDisconnect(1)
local members
for _, c in ipairs(rt.state.convoys) do if c.convoyId == cid2 then members = c.members end end
assert(members[2].status == 'offline')
sent = {}
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.1' })
for _, c in ipairs(rt.state.convoys) do if c.convoyId == cid2 then members = c.members end end
assert(members[2].status == 'joined')
-- sweep announces ended convoys and persists; announce=false silences chat
chats = {}
now = 1000 + 7201
rt:onSweep()
assert(#rt.state.convoys == 0 and #chats == 1 and chats[1].text:find('Convoy ended', 1, true))
local quiet = CE.newRuntime({ mp = mp, util = util, fs = memfs(), now = function() return 1000 end, statePath = 'q.json', log = function() end, config = { announce = false } })
quiet:boot(); chats = {}
quiet:onHello(1, { proto = 1, addon = '0.15.0-coop.1' }); quiet:onHello(2, { proto = 1, addon = '0.15.0-coop.1'; })
quiet:onBoardPublish(2, { offers = { offer(1) } }); quiet:onBoardClaim(2, { boardId = '1' })
assert(#chats == 0)
-- install registers the two new events and globals exist
assert(type(CE_onConvoyJoin) == 'function' and type(CE_onConvoyUpdate) == 'function')
local registered = {}
CE.install({ RegisterEvent = function(n) registered[#registered + 1] = n end, TriggerClientEvent = function() end }, util, { fs = memfs(), now = function() return 1 end, statePath = 'i.json', log = function() end })
assert(table.concat(registered, ',') == 'ceCoopHello,ceCoopBoardPublish,ceCoopBoardClaim,ceCoopBoardClose,ceCoopConvoyJoin,ceCoopConvoyUpdate,onPlayerDisconnect,ceCoopSweep')
print('coop-convoy task3 ok')
```
The `CE.install` call leaves module-local `active` pointing at the installed runtime for the rest of this test file; place this block last.

- [ ] **Step 2: Run to verify it fails**

Run the suite — Expected: FAIL (`rt:onConvoyJoin` nil, welcome has no `convoys`).

- [ ] **Step 3: Implement in `coop/server/CargoEarthCoop/main.lua`**

- `boot()`: after loading a state (`st` from `loadState`) set `st.convoys = type(st.convoys) == 'table' and st.convoys or {}` and `st.convoySeq = type(st.convoySeq) == 'number' and st.convoySeq or 0` (also for `newState` states this is harmless). No schema reset.
- Welcome adds `convoys = CE.convoyView(st)` and `config = { offerTtlSeconds = cfg.offerTtlSeconds, maxOffersPerPublisher = cfg.maxOffersPerPublisher, convoyTtlSeconds = cfg.convoyTtlSeconds, maxConvoySize = cfg.maxConvoySize }`.
- `broadcastBoard` msg adds `convoys = CE.convoyView(self.state)`.
- `onHello`: after `self.offlineSince[key] = nil`, `if CE.convoyReconnect(self.state, key, self.nowFn()) then self:persist() end` before sending welcome/broadcast.
- `onDisconnect`: after removing the session, if no other session shares the key: `self.offlineSince[s.key] = self.nowFn(); if CE.convoyDisconnect(self.state, s.key, self.nowFn()) then self:persist() end`.
- `onBoardClaim`: capture `local ok, res, conv = CE.claim(...)`; success reply `{ boardId = id, ok = true, job = res, convoyId = conv }`; if `conv` then `self:announce(s.name .. ' started a convoy: ' .. tostring(res and self.state ...))` — use the convoy title from the offer's summary (`local title`), not `res` (the job payload): look up the created convoy in `self.state.convoys` by `conv` and use `c.summary.title`.
- `onBoardClose`: snapshot `local before = self:convoyTitles()` (`convoyId -> summary.title`); after `CE.close`, if rev changed persist + `self:announceEnded(before)` + broadcast.
- `rt:convoyTitles()` helper; `rt:announceEnded(before)` announces `'Convoy ended: ' .. title` for each id present in `before` but missing from `self.state.convoys`; `rt:announce(text)` as in the contract.
- `onConvoyJoin(pid, data)`: session lookup via `pidKey(pid)` like other handlers; `msg = decode(data)`; `id = tostring(msg.convoyId or '')`; call `CE.convoyJoin(self.state, s.key, s.name, id, self.nowFn(), self.config)`; success → send to `s.pid` `ceCoopConvoyJob {convoyId = id, ok = true, job = job}`, announce `s.name .. ' joined the convoy: ' .. title`, persist, broadcast; failure → send to `s.pid` `ceCoopConvoyJob {convoyId = id, ok = false, err = err}`. If `CE.convoyJoin` bumped rev because of expiry removal, persist + announceEnded + broadcast even on failure when `state.rev ~= revBefore`.
- `onConvoyUpdate(pid, data)`: session lookup; `msg`; `status = msg.status`; snapshot titles; `revBefore = state.rev`; `local ok = CE.convoyUpdate(self.state, s.key, tostring(msg.convoyId or ''), status, self.nowFn(), self.config)`; if `ok and state.rev ~= revBefore` persist + announceEnded(before) + broadcast.
- `onSweep`: snapshot titles before `CE.sweep`; when changed persist + announceEnded + broadcast.
- Add globals `CE_onConvoyJoin`, `CE_onConvoyUpdate`; register `ceCoopConvoyJoin` → `'CE_onConvoyJoin'`, `ceCoopConvoyUpdate` → `'CE_onConvoyUpdate'` in `CE.install` between `ceCoopBoardClose` and `onPlayerDisconnect` (order matters for the test's exact string).

- [ ] **Step 4: Run to verify it passes**

Run: `node tests/run.cjs` — Expected: `coop-convoy task3 ok`, rest green.

- [ ] **Step 5: Commit**

```bash
git add coop/server/CargoEarthCoop/main.lua tests/coop-convoy.lua
git commit -m "feat(coop): server runtime convoy events, broadcast views and chat announce"
```

---

### Task 4: Client protocol helpers for convoy jobs

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua`
- Modify: `tests/coop-convoy.lua`

**Interfaces:**
- Consumes: `P.sanitize`, `P.claimJob`, `validPoint` from phase 1.
- Produces: `P.claimJob(boardId, job, convoyId)` (optional third arg); `P.joinJob(convoyId, job)` → `job | nil`.

- [ ] **Step 1: Write the failing tests** appended to `tests/coop-convoy.lua` (this section uses `require('cargoEarth/coop_protocol')`; the fast runner puts `mod/cargo_earth/lua/ge/extensions/?.lua` on `package.path`; `tests/run.cjs` prepends the same path)

```lua
local P = require('cargoEarth/coop_protocol')
local truck = { id = 'd1>d2:gravel:1', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', trailer = 'tipper', km = 40, pay = 4200, haul = { tier = 'semi', kind = 'dryBulk' }, paymentId = 'old', startedAt = 9,
  coop = { boardId = 'stale', convoyId = 'stale' }, fn = function() end }
local leader = P.claimJob('5', truck, 'c7')
assert(leader.coop.boardId == '5' and leader.coop.convoyId == 'c7' and leader.id == 'd1>d2:gravel:1:coop:5')
assert(leader.paymentId == nil and leader.startedAt == nil and leader.fn == nil)
local noConvoy = P.claimJob('5', truck)
assert(noConvoy.coop.boardId == '5' and noConvoy.coop.convoyId == nil)
local joiner = P.joinJob('c7', truck)
assert(joiner.id == 'd1>d2:gravel:1:convoy:c7' and joiner.coop.convoyId == 'c7' and joiner.coop.boardId == nil)
assert(joiner.coop ~= truck.coop and joiner.haul ~= truck.haul and joiner.paymentId == nil and joiner.startedAt == nil)
assert(joiner.fn == nil and joiner.pay == 4200 and joiner.haul.tier == 'semi')
assert(P.joinJob('c7', { from = {} }) == nil and P.joinJob('c7', 'nope') == nil)
assert(P.joinJob(12, { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } }, pay = 1 }).id == 'coop:convoy:12')
-- joinJob accepts numeric convoyId and always produces a string coop id
assert(P.joinJob(12, { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } } }).coop.convoyId == '12')
print('coop-convoy task4 ok')
```
Make sure this block runs before any later block that re-installs global BeamMP fakes; it does not need them.

- [ ] **Step 2: Run to verify it fails**

Run: `node tests/run.cjs` — Expected: FAIL (`P.joinJob` nil / `convoyId` nil).

- [ ] **Step 3: Implement in `coop_protocol.lua`**

Extend `P.claimJob`: after building `copy.coop = { boardId = tostring(boardId) }`, if `convoyId ~= nil then copy.coop.convoyId = tostring(convoyId) end`. Add `P.joinJob(convoyId, job)`: table check, `P.sanitize(job)`, `validPoint(copy.from)` and `validPoint(copy.to)` check (return nil otherwise), strip `paymentId`/`startedAt`, set `copy.coop = { convoyId = tostring(convoyId) }` (replaces any stale `coop` from the payload), `copy.id = tostring(copy.id or 'coop') .. ':convoy:' .. tostring(convoyId)`, return `copy`.

- [ ] **Step 4: Run to verify it passes**

Run: `node tests/run.cjs` — Expected: `coop-convoy task4 ok`, `coop-client task6..8` still green (phase-1 `claimJob` calls with two args keep working).

- [ ] **Step 5: Commit**

```bash
git add mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua tests/coop-convoy.lua
git commit -m "feat(coop): joinJob protocol helper and convoyId on claimJob"
```

---

### Task 5: Client session: convoy state, join, handlers, job-end updates, phone projection

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua`
- Modify: `tests/coop-convoy.lua`

**Interfaces:**
- Consumes: Task 4 `P.claimJob(id, job, convoyId)`, `P.joinJob(id, job)`; wire messages from the contract.
- Produces: `coop.joinConvoy(convoyId)` → bool; `coop.phoneState().convoys` / `.pendingConvoy`; handler `ceCoopConvoyJob`; `coop.onJobEnded` convoy updates.

- [ ] **Step 1: Write the failing tests** appended to `tests/coop-convoy.lua`

Because earlier files (`tests/coop-client.lua`) leave global BeamMP fakes installed, this section installs fresh ones and clears the module cache:
```lua
local sent2, handlers2 = {}, {}
local tokenMsg, tokenN = {}, 0        -- one token map for both directions
local function token(t) tokenN = tokenN + 1; local k = 'tk' .. tokenN; tokenMsg[k] = t; return k end
_G.jsonEncode = function(t) return token(t) end
_G.jsonDecode = function(s) if type(s) == 'string' and tokenMsg[s] then return tokenMsg[s] end return s end
_G.TriggerServerEvent = function(name, data) sent2[#sent2 + 1] = { name = name, data = jsonDecode(data) } end
_G.AddEventHandler = function(name, fn) handlers2[name] = fn end
local function deliver(name, msg) local h = assert(handlers2[name], 'no handler ' .. name); h(token(msg)) end
package.loaded['cargoEarth/coop'] = nil
local coop = require('cargoEarth/coop')
local taken, takeOk = {}, true
local fakeS = { mode = 'trucking', job = nil, orders = {}, offers = {} }
local fakeCore = { takeJob = function(j) if not takeOk then return false end; taken[#taken + 1] = j; fakeS.job = j; return true end,
  generate = function() end }
coop.setup(fakeCore, fakeS, { inOwnCar = function() return true end })
coop.onWorldReady(); coop.tick(1)
assert(#sent2 == 1 and sent2[1].name == 'ceCoopHello' and sent2[1].data.proto == 1)
sent2 = {}
local bigSummary = { title = 'Gravel', from = { name = 'Quarry' }, to = { name = 'Site' }, pay = 4200 }
local leaderJob = { id = 'j1', kind = 'cargo', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', pay = 4200, haul = { tier = 'semi', kind = 'dryBulk' } }
```
Tests to assert (split into `print('coop-convoy task5a ok')` after the first four and `print('coop-convoy task5b ok')` at the end):
1. **Welcome projection**: deliver `ceCoopWelcome {proto=1, serverId='s', playerKey='kA', rev=3, board={}, convoys={{convoyId='c1', kind='trucking', summary=bigSummary, leaderKey='kB', leaderName='Bob', joinOpen=true, members={{key='kB',name='Bob',status='joined'}}}}}` with `config={maxConvoySize=4}`; `coop.active()` true; `ps = coop.phoneState()`; `#ps.convoys == 1`; `c = ps.convoys[1]` with `leader == 'Bob'`, `isLeader == false`, `joinOpen == true`, `full == false`, `mine == nil`, `members[1].status == 'joined'`, `canJoin == true`, `pending == false`; `ps.pendingConvoy == false`.
2. **Join sends claim**: `assert(coop.joinConvoy('c1') == true)`; last sent `{name='ceCoopConvoyJoin', data={convoyId='c1'}}`; `coop.phoneState().pendingConvoy == true` and `canJoin == false`; a second `coop.joinConvoy('c2')` while pending returns false and sends nothing.
3. **Full error and busy player**: deliver `ceCoopConvoyJob {convoyId='c1', ok=false, err='full'}` → pending cleared, `phoneState().notice == 'Convoy is full.'`. Then set `fakeS.job = {}`; `assert(coop.joinConvoy('c1') == false)`; no new sent message; `phoneState().notice == 'Finish your active job first.'`; `fakeS.job = nil`.
4. **Successful join injects a fresh job**: `assert(coop.joinConvoy('c1') == true)`; deliver `ceCoopConvoyJob {convoyId='c1', ok=true, job=leaderJob}`; `#taken == 1`; `taken[1].id == 'j1:convoy:c1'` and `taken[1].coop.convoyId == 'c1'` and `taken[1].coop.boardId == nil`; `taken[1].paymentId == nil` and `taken[1].haul ~= leaderJob.haul`; pending cleared.
   (`taken` holds the injected job; `fakeS.job` was set by fakeCore — clear `fakeS.job = nil` and reset `taken = {}` before the next test.)
5. **Failure errors map to notices**: for each `{err='gone', text='Convoy has ended.'}`, `{err='closed', text='Convoy is no longer open.'}`, `{err='expired', text='Convoy expired.'}`: join again, deliver `{convoyId='c1', ok=false, err=err}`, assert `phoneState().notice == text` and pending cleared. (Clock stays fixed during these; notices expire only after 6 s.)
6. **Injection failure sends canceled update**: `takeOk = false`; join; deliver ok job; last sent `ceCoopConvoyUpdate {convoyId='c1', status='canceled'}`; notice `'Cannot take this convoy job here (check your vehicle).'`; `takeOk = true`.
7. **Job end for joiner sends only convoy update**: call `coop.onJobEnded({ coop = { convoyId = 'c1' } }, 'delivered')` twice → exactly one `ceCoopConvoyUpdate {convoyId='c1', status='delivered'}` in `sent2`; same for `'canceled'`/`'failed'` → `status='canceled'`. A leader job `{ coop = { boardId = '5', convoyId = 'c9' } }` sends only `ceCoopBoardClose` (no convoy update); a leader job `{ coop = { boardId = '6', convoyId = 'c9' } }` with outcome `'delivered'` sends `outcome='delivered'`.
8. **Board update carries convoys**: deliver `ceCoopBoard {rev=4, board={}, convoys={{convoyId='c2', ..., leaderKey='kA', leaderName='Alice', members={{key='kA',name='Alice',status='joined'},{key='kZ',name='Zed',status='delivered'}}}}}`; phoneState shows `c2` with `isLeader == true`, `mine == 'joined'`, and `Zed` member `status == 'delivered'`; `canJoin == false` for the member's own convoy. A stale rev (`rev=2`) is ignored.
9. **Phone projection flags**: convoy with 4 members (maxConvoySize 4) → `full == true` and `canJoin == false`; convoy with `joinOpen=false` → `canJoin == false`; `pendingConvoy` true only while a join is pending.
10. **Pending timeout and reset**: set a pending join, `coop.tick(11)` → pending cleared and notice `'No answer from server.'`; `coop.reset()` clears `phoneState().convoys` (after another welcome with convoys, reset, then phoneState is nil/no convoys once unavailable — assert `coop.active() == false` and that a fresh welcome yields `convoys == {}`).

- [ ] **Step 2: Run to verify it fails**

Run: `node tests/run.cjs` — Expected: FAIL (`coop.joinConvoy` nil, `phoneState().convoys` nil).

- [ ] **Step 3: Implement in `coop.lua`**

- Add locals `convoys = {}`, `pendingConvoyId = nil`, `pendingConvoyAt = nil`.
- `onWelcome`: `convoys = type(m.convoys) == 'table' and m.convoys or {}`. `onBoard`: copy `convoys` along with `board`/`online` under the same rev gate.
- `onClaimResult`: `local job = P.claimJob(id, m.job, m.convoyId)`.
- New `onConvoyJob(m)`: `local id = tostring(m.convoyId or '')`; `if pendingConvoyId == nil or id ~= tostring(pendingConvoyId) then return end`; clear pending; if `m.ok ~= false` and `type(m.job) == 'table'` → `local job = P.joinJob(id, m.job)`; if not job → notice `'Invalid convoy job from server.'`, return; `pcall(core.takeJob, job)`; if result `== true` clear notice else send `ceCoopConvoyUpdate { convoyId = id, status = 'canceled' }` and notice `'Cannot take this convoy job here (check your vehicle).'`; else error map: `full` → `'Convoy is full.'`, `closed` → `'Convoy is no longer open.'`, `gone` → `'Convoy has ended.'`, `expired` → `'Convoy expired.'`, `bad_request` → `'Bad request.'`, else `'Server refused the convoy job.'`; set `noticeAt = clock`.
- `ensureHandlers`: add `add('ceCoopConvoyJob', function(data) local m = decode(data); if m then onConvoyJob(m) end end, 'cargoEarthCoop')`.
- `joinConvoy(convoyId)`: per contract. Exact notice for a busy player: `'Finish your active job first.'` with `noticeAt = clock`. Also return false without a notice when not welcomed / pending.
- `onJobEnded`: per contract with separate dedupe keys. Preserve the existing phase-1 behavior for a boss-only job (`boardId` only). Use `outcome == 'delivered'` → `'delivered'`, anything else → `'canceled'` for convoy updates.
- `tick`: inside the welcomed/refused branch, also expire `pendingConvoyId` after 10 s (clear + `'No answer from server.'`). Careful: the pending-board timeout already sets the same notice; keep both independent.
- `dropSession` and `reset`: clear `convoys`, `pendingConvoyId`, `pendingConvoyAt`.
- `phoneState`: build `convoys` array exactly per the contract (use `tonumber(cfg.maxConvoySize) or 4`), return `convoys = convoys, pendingConvoy = pendingConvoyId ~= nil`.

- [ ] **Step 4: Run to verify it passes**

Run: `node tests/run.cjs` — Expected: `coop-convoy task5a ok`, `coop-convoy task5b ok`, `coop-client task6..8` still green.

- [ ] **Step 5: Commit**

```bash
git add mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua tests/coop-convoy.lua
git commit -m "feat(coop): client convoy join, handlers, status updates and phone projection"
```

---

### Task 6: Core action + phone UI for convoys

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua`
- Modify: `mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`
- Modify: `tests/phone.cjs`
- Modify: `tests/run.cjs`

**Interfaces:**
- Consumes: `coop.joinConvoy(convoyId)`, `phoneState().convoys` from Task 5.
- Produces: `phoneAction('coopJoinConvoy', convoyId)`; convoys section in the Work tab co-op card.

- [ ] **Step 1: Write the failing tests**

Append to `tests/phone.cjs` (after the existing co-op block, same pattern):
```js
// Co-op convoys: active convoy list with Join inside the shared board card
for (const text of [
  'ng-repeat="c in s.coop.convoys track by c.convoyId"',
  'ng-click="act(\'coopJoinConvoy\', c.convoyId)"',
  'c.canJoin && !c.pending',
  'No active convoys.',
  'c.members track by m.key',
]) assert(directive.template.includes(text), 'Template is missing co-op convoy piece: ' + text)
{
  hold = true
  const n = commands.length
  scope.act('coopJoinConvoy', 'c1')
  assert(commands[n].includes('pcall(cargoEarth_core.phoneAction, "coopJoinConvoy", "c1")'), 'convoy Join sends coopJoinConvoy with the convoy id')
  hold = false
}
```
Run: `node tests/phone.cjs` — Expected: FAIL on the first missing template string.

In `tests/run.cjs`, add to the co-op phone hook block:
```js
  if (!src.includes("a == 'coopJoinConvoy'")) throw new Error('co-op phone hook missing (phoneAction coopJoinConvoy): ' + "a == 'coopJoinConvoy'")
```
(Run `node tests/run.cjs` once to see it fail on this check before implementing.)

- [ ] **Step 2: Implement in `core.lua`**

In `M.phoneAction`, directly after the `coopTake` line add (no new top-level local):
```lua
  if a == 'coopJoinConvoy' then M.coop.joinConvoy(tostring(orderId or '')) return M.phoneState() end
```

- [ ] **Step 3: Implement in `app.js`**

Inside the existing `.cep-card.cep-coop` block, after the `Refresh offers` button, add (same string-concatenation style):
```js
      '<div class="cep-label">Convoys</div>' +
      '<div class="cep-card" ng-repeat="c in s.coop.convoys track by c.convoyId">' +
        '<div><b>{{ c.summary.title }}</b> <small>by {{ c.leader }}</small></div>' +
        '<div class="cep-sub">{{ c.summary.from.name }} -> {{ c.summary.to.name }} - {{ fmt.money(c.summary.pay) }}</div>' +
        '<div class="cep-sub"><span ng-repeat="m in c.members track by m.key">{{ m.name }} ({{ m.status }}){{ $last ? "" : ", " }}</span></div>' +
        '<button class="cep-sm go" ng-if="c.canJoin && !c.pending" ng-click="act(\'coopJoinConvoy\', c.convoyId)">Join</button>' +
        '<div class="cep-sub" ng-if="c.pending">Joining...</div>' +
        '<div class="cep-sub" ng-if="c.mine">You are in this convoy ({{ c.mine }})</div>' +
      '</div>' +
      '<div class="cep-sub" ng-if="s.coop.status === \'active\' && (!s.coop.convoys || !s.coop.convoys.length)">No active convoys.</div>' +
```
Keep the existing offers block unchanged above it. `s.coop.notice` continues to show convoy notices.

- [ ] **Step 4: Run the focused tests, then the suite**

Run: `node tests/phone.cjs` → all phone checks pass. Then `node tests/run.cjs` → full suite green including the new `coopJoinConvoy` source check.

- [ ] **Step 5: Commit**

```bash
git add mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js tests/phone.cjs tests/run.cjs
git commit -m "feat(coop): phone convoy list and coopJoinConvoy action"
```

---

### Task 7: Two-client loopback test through the real server runtime

**Files:**
- Create: `tests/coop-loopback.lua`
- Modify: `tests/run.cjs`

**Interfaces:**
- Consumes: server runtime from Task 3, client module from Task 5, `coop_protocol` from Task 4.
- Produces: queue-based two-client integration test; no product code changes expected (if it uncovers a bug, fix the owning module and add a unit assertion there).

- [ ] **Step 1: Build the loopback harness** in `tests/coop-loopback.lua`

The harness (write it fully before adding scenarios; structure):
```lua
local base = string.gsub(CARGO_EARTH_ROOT or '.', '\\', '/')
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')

-- shared JSON token transport: every encoded value is a short string token
local tokens, tok = {}, 0
local function encode(t) tok = tok + 1; local k = 't' .. tok; tokens[k] = t; return k end
local function decode(s) if type(s) == 'string' and tokens[s] then return tokens[s] end return s end
_G.jsonEncode, _G.jsonDecode = encode, decode

local queue = {}
local function push(ev) queue[#queue + 1] = ev end
local clients, byPid, handlers, current = {}, {}, {}, nil
_G.TriggerServerEvent = function(name, data) push({ dir = 'c2s', pid = current, event = name, data = data }) end
_G.AddEventHandler = function(name, fn) handlers[current][name] = fn end
local function newClient(pid, name, mode)
  local S = { mode = mode or 'trucking', job = nil, orders = {}, offers = {}, personal = { money = 1000 } }
  local self = { pid = pid, name = name, S = S, handlers = {} }
  handlers[pid] = self.handlers
  function self.takeJob(job)
    if S.job then return false end
    S.job = job; S.orders[#S.orders + 1] = { job = job, phase = 'toPickup' }; return true
  end
  function self.generate() end
  package.loaded['cargoEarth/coop'] = nil
  local coop = require('cargoEarth/coop')
  coop.setup({ takeJob = self.takeJob, generate = self.generate }, S, { inOwnCar = function() return true end })
  self.coop = coop
  self.helloDone = false
  function self.enter() current = pid end        -- switch global transport sender
  clients[#clients + 1] = self; byPid[pid] = self
  return self
end
```
Server side: real `CE.newRuntime` with a fake `mp` whose `TriggerClientEvent(pid, event, data)` does `push({ dir = 's2c', pid = pid, event = event, data = data })`; `GetPlayerName`/`GetPlayerIdentifiers` read from `byPid`; `SendChatMessage` records chats; `util = { JsonEncode = encode, JsonDecode = decode }`; a `memfs()` for persistence; controllable `now`.
`flush()` drains the queue in FIFO order until empty (guard max 1000 deliveries): for `c2s`, `current = ev.pid`, map event name to runtime method (`ceCoopHello`→`onHello`, `ceCoopBoardPublish`→`onBoardPublish`, `ceCoopBoardClaim`→`onBoardClaim`, `ceCoopBoardClose`→`onBoardClose`, `ceCoopConvoyJoin`→`onConvoyJoin`, `ceCoopConvoyUpdate`→`onConvoyUpdate`) and pass `decode(ev.data)`; for `s2c`, look up `byPid[ev.pid].handlers[ev.event]` (assert it exists for welcomed clients) and call it with `encode(ev.data)` while `current = ev.pid`, restoring `current` afterwards. `worldReady()` helper calls `c.enter(); c.coop.onWorldReady()` on both; then `tick` each client with `t=1`, `flush()`, then `tick` enough to pass the 10 s hello retry if needed (first hello sends immediately once `wantHello` is set).

- [ ] **Step 2: Write the scenarios** (each starts from a fresh server runtime + fresh clients)

1. **Publish / claim race, no double win**: Alice (pid 1, trucking) enters, publishes `S.offers` of two descriptors via `coop.publishOffers()`; after flush Bob (pid 2) sees 2 open offers on `phoneState()`. Both call `coop.take(id1)` before any flush (queue holds both claims); `flush()` → exactly one client has a job in `S.orders` and the other got `taken` notice; server board shows one claimed offer by the winner's key.
2. **Convoy join gives both equivalent jobs**: Alice claims `id1` (convoyable) → her injected job has `coop.boardId == id1` and `coop.convoyId == c1`; Bob's `phoneState().convoys` shows `c1` with `canJoin == true`, `mine == nil`. Bob calls `coop.joinConvoy(c1)`; `flush()` → Bob has an injected job with `coop.convoyId == c1`, `coop.boardId == nil`, same `from`, `to`, `pay`, `kind` as Alice's, but different `id` and `paymentId == nil`; Bob's `phoneState().convoys[1].mine == 'joined'`; Alice sees `members` with Bob; both personal `S.personal.money` values are still 1000 (server state has no money fields).
3. **Both deliver**: Alice `onJobEnded(jobA,'delivered')`, Bob `onJobEnded(jobB,'delivered')`, flush → server `#state.convoys == 0`, board entry gone, both clients' `phoneState().convoys` empty after broadcast, no client sent a `ceCoopBoardClose` for Bob's job (assert via recorded sent events).
4. **One cancels**: fresh pair in convoy; Bob `onJobEnded(jobB,'canceled')` → convoy still exists with Bob `canceled`, Alice `joined`, `joinOpen == true`; a third player can still join remaining slot until `maxConvoySize`; Bob's local job completion does not touch Alice's `S.orders`.
5. **Leader cancels**: leader Alice ends with `'canceled'` → `joinOpen == false`, Alice member `canceled`, reopened board offer exists, Bob's `canJoin == false` for that convoy, Bob's local job stays; Bob delivers → convoy removed from server and all clients.
6. **Disconnect / reconnect before TTL, expiry after TTL**: Bob disconnects (call `rt:onDisconnect(2)` after `client.enter(); ...`? use a helper `disconnect(client)` that removes the session via the runtime; the client itself stays alive for rejoin) → Bob's member status `offline`; reconnect via new hello (`coop.reset(); coop.onWorldReady(); tick; flush`) → `joined` again; then disconnect, advance `now` by `claimOfflineTtlSeconds + 1`, `rt:onSweep()`, flush → Bob `canceled`, convoy closed when all done; Bob's local job still settles normally.
7. **Convoy TTL**: advance `now` past `convoyTtlSeconds`, `rt:onSweep()`, flush → convoys empty on server and all clients; clients' local jobs still present and deliverable.
8. **Server restart**: create runtime on the same `memfs` path, `boot()` → offers/convoys equal to before (persisted), then stale convoy from before restart can still be joined by a connected client after hello; expired convoy removed by sweep.
9. **Join with no job / invalid**: joining a nonexistent convoy yields `gone` notice and no job; a client whose `takeJob` returns false (simulate equipment mismatch via a flag on the client's fake core) sends `ceCoopConvoyUpdate canceled` and the server membership becomes `canceled`.

Use `print('coop-loopback ok')` at the end. Add the file in `tests/run.cjs` after `tests/coop-convoy.lua` with `CARGO_EARTH_ROOT` reset before it.

- [ ] **Step 3: Run to verify**

Run: `node tests/run.cjs` — Expected: `coop-loopback ok`. If a scenario exposes a product bug, fix the responsible module and add a focused unit assertion to `tests/coop-convoy.lua`; never special-case tests in product code.

- [ ] **Step 4: Commit**

```bash
git add tests/coop-loopback.lua tests/coop-convoy.lua tests/run.cjs coop/server/CargoEarthCoop/main.lua mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua
git commit -m "test(coop): two-client convoy loopback through the server runtime"
```

---

### Task 8: README, full verification

**Files:**
- Modify: `coop/README.md`

**Interfaces:**
- Consumes: everything above.
- Produces: documentation only.

- [ ] **Step 1: Update `coop/README.md`**

Add/change:
- What it does: convoys — claiming a convoyable offer opens a convoy; other players see it under **Convoys** in the shared board card and press **Join**; each member hauls their own copy to the same destination and is paid locally; member statuses (`joined`, `offline`, `delivered`, `canceled`) show on the phone.
- Not yet: taxi/bus/coach/tow convoy rules (phase 3); no Leave action, no convoy card on the driving screen (optional later).
- Protocol tables: add `ceCoopConvoyJoin`, `ceCoopConvoyJob`, `ceCoopConvoyUpdate`; note `ceCoopBoard`/`ceCoopWelcome` now carry `convoys` (no `leaderJob`), welcome config has `convoyTtlSeconds` and `maxConvoySize`, `ceCoopClaimResult` carries `convoyId` when a convoy was opened.
- Config keys/defaults: `convoyTtlSeconds = 7200`, `maxConvoySize = 4`, `maxConvoys = 32`, `announce = true` (chat notices via server `MP.SendChatMessage(-1, text)`; needs in-game signature check, set `announce = false` to silence).
- Tests: describe `tests/coop-convoy.lua` (server pure/runtime convoy ops, protocol, client session) and `tests/coop-loopback.lua` (two fake clients through the server runtime: claim race, convoy join/deliver/cancel, disconnect/rejoin, expiry, restart).
- Limitations/open in-game items: joinable only when the joiner has no active job (the same one-active-job rule as stock); leader's cancel closes joining but keeps tracking remaining members until they finish or TTL; disconnect marks `offline` and counts as canceled after `claimOfflineTtlSeconds`; phase-1 state files load unchanged; remove the "Convoys are phase 2" wording from the limitations list.

- [ ] **Step 2: Full verification**

```powershell
npm test
git status --short   # only intended files changed/untracked
```
Expected: all tests pass (including `coop-server task2..5 ok`, `coop-client task6..8 ok`, `coop-convoy task1..5 ok`, `coop-loopback ok`, phone tests).

- [ ] **Step 3: Commit**

```bash
git add coop/README.md
git commit -m "docs(coop): phase 2 convoy behaviour, protocol and tests"
```

---

## Self-Review Notes

- Spec coverage for phase 2: convoy creation on claim + join + cloned job injection (§7), member statuses/leader cancel/close/all-done/TTL (§7), disconnect offline + TTL cancel + reconnect (§7), board/welcome/claim payloads (§6.2), `job.coop = {boardId, convoyId}` metadata and rejoin reconcile (§6.3), persistence of convoys with phase-1 compatibility (§9), phone convoy list with Join and statuses (§10), optional chat announce (§7, guarded), tests and loopback (§13). Deliberately deferred: `coopLeaveConvoy`/`coopClose` phone actions and convoy card on the active-job driving screen (not required by §7 UI bullets; revisit in phase 3/4 if needed), taxi/bus/coach/tow descriptors (phase 3), packaging (phase 4).
- The joiner never owns the board offer: `onJobEnded` for a joiner sends only `ceCoopConvoyUpdate`; the server settles the leader's convoy membership inside `CE.close`, so leader job end needs no second message.
- `CE.close(..., 'canceled')` still reopens the board offer (phase-1 behavior); its `convoyId` is cleared so a later claim opens a new convoy. The old convoy keeps tracking remaining joined members until done/TTL.
- Shared phase-1 helpers and field names (`pidKey`, `s.pid`, `summaryView`, `claimJob`, `phoneState` fields `status/notice/online/offers/pending/serverId`) are reused unchanged; new fields are additive.
- Keep the new test file's globals isolated: `tests/coop-convoy.lua` and `tests/coop-loopback.lua` run after `tests/coop-client.lua`, which leaves `_G.TriggerServerEvent`, `_G.AddEventHandler`, `_G.jsonEncode`, `_G.jsonDecode` and a loaded `cargoEarth/coop` instance behind; each new file installs its own fakes and clears `package.loaded['cargoEarth/coop']` before requiring fresh instances.
