# Cargo Earth Co-op Phase 3 - Taxi and Tow Board Adapters Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Broaden the shared dispatch board and convoys to taxi rides (solo, non-convoyable) and tow jobs (convoyable), using the existing stock take path with a mode switch for taxi.

**Architecture:** No new server state or events. `coop_protocol.descriptor(mode, job)` learns two more job shapes; `coop.publishOffers` publishes taxi offers from `S.offers` while `S.mode == 'taxi'` and treats `job.tow` in trucking offers as kind `tow`; `M.takeJob(j)` switches the player's work mode to `taxi` before `takeJob(j)` when a claimed taxi ride is injected. Bus/coach shifts stay personal (see Global Constraints).

**Tech Stack:** Lua 5.3 run under fengari 0.1.5 / Node (`npm test`), BeamMP plugin single file unchanged for this phase.

**Spec:** `docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md` (sections 6.3, 7, 12 phase 3, 14).

## Global Constraints

- Personal careers, saves, money and payout stay local and stock; no server economy.
- `job.coop` on an active job stays the only co-op metadata in personal saves.
- Single-player / server without plugin remains a strict no-op; `M.VERSION = '0.15.0-coop.1'`, protocol `1` unchanged.
- Taxi offers are NOT convoyable (`convoyable = false`); courier, trucking and tow are convoyable (`convoyable = true`).
- Bus and coach shifts are employment shifts that depend on helper line/station data and a depot loaner-vehicle swap with parking; they are not self-contained job payloads, so in phase 3 they are NOT published to the board and stay personal. Company-shift and own-trailer pooled jobs stay excluded as before.
- `core.lua` is at Lua's 199 top-level `local` limit: never add a top-level `local` there; use nested locals or `M.*` fields.
- Server plugin `coop/server/CargoEarthCoop/main.lua` is not changed in this phase.
- Run `npm test` (about 100 s) before each commit. Fast single-file runner: `node "$env:TEMP\opencode\run-coop.cjs" "C:/Users/PC/cargo-earth-coop/tests/<file>.lua"`; it prepends 2 lines, so Lua error line = file line + 2.
- PowerShell: never use `Set-Content -Encoding utf8` (adds BOM that breaks the Lua runner); use the write/edit tools.

## Review Focus

- A taxi ride claimed while the player is in another work mode still becomes an active taxi job (mode switched first) or is cleanly refused and closed on the board, never silently dropped while left claimed.
- A tow offer published with the publisher's own trailer (no `tow.borrow`) is claimed by a player without a trailer: `takeJob` adds the borrowed-trailer legs to the claimer's copy only, without touching the board's copy for later convoy joiners.
- A convoy joined for a tow job gets its own copy of the tow job (`id = ...:convoy:<convoyId>`), never the leader's job table and never the leader's payment id.
- A mode change caused by claiming a taxi ride must not kick the player out of an existing job or employment.
- Taxi descriptors never create a server convoy and cannot be joined.

---

### Task 1: Protocol descriptors for taxi and tow

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua`
- Test: `tests/coop-adapters.lua` (new)
- Modify: `tests/run.cjs` (run the new test file after `coop-loopback.lua`, resetting `CARGO_EARTH_ROOT` first)

**Interfaces:**
- Consumes: `P.sanitize`, existing `P.descriptor(mode, job) -> desc | nil, err`, `P.claimJob(boardId, job, convoyId)`, `P.joinJob(convoyId, job)`.
- Produces: `P.descriptor('taxi', taxiJob)` -> `{kind='taxi', convoyable=false, summary={title, cargoLabel, from, to, pay, distanceKm, requirements}, job}`; `P.descriptor('trucking', towJob)` -> `{kind='tow', convoyable=true, summary={...}, job}`. Requirement labels: taxi = `'Taxi, 1 seat'` or `'Taxi, N seats'` (`job.taxi.people`); tow = `tow 'Tow hitch'` for class `light`, `'Tow hitch, small car trailer'` for `small`, `'Tractor, flatbed'` for `heavy` (unknown class -> `'Tow hitch'`).

- [ ] **Step 1: Write the failing tests in `tests/coop-adapters.lua`**

Start the file with the same package path setup as `tests/coop-convoy.lua` (read that file's header and copy its `CARGO_EARTH_ROOT`/`package.path` lines for `cargoEarth/coop_protocol`), then:

```lua
local P = require('cargoEarth/coop_protocol')
local taxiJob = { id = 'taxi:address:1>sight:2', kind = 'taxi', cargo = 'passengers', cargoName = '2 passengers', handling = 'Fragile',
  taxi = { people = 2, mode = 'rush', fare = { fare = 300 }, pickupRoadKm = 0.5 }, pay = 335,
  from = { id = 'address:1', n = 'Main St 1', town = 'X', g = { 50, 14 } }, to = { id = 'sight:2', n = 'Museum', town = 'X', g = { 50.05, 14.05 } },
  km = 4, minutes = 10, fuelAllowance = 20, carBonus = 15, paymentId = 'd1', startedAt = 123 }
local taxi = assert(P.descriptor('taxi', taxiJob))
assert(taxi.kind == 'taxi' and taxi.convoyable == false)
assert(taxi.summary.title == '2 passengers' and taxi.summary.pay == 335 and taxi.summary.distanceKm == 4)
assert(taxi.summary.requirements == 'Taxi, 2 seats')
assert(taxi.summary.from.name == 'Main St 1' and taxi.summary.to.name == 'Museum')
assert(taxi.job.paymentId == nil and taxi.job.startedAt == nil and taxi.job.taxi.people == 2)
local one = P.descriptor('taxi', { cargoName = 'Passenger', taxi = { people = 1 }, pay = 50, km = 2,
  from = { n = 'A', g = { 50, 14 } }, to = { n = 'B', g = { 50.1, 14.1 } } })
assert(one.summary.requirements == 'Taxi, 1 seat')
local towJob = { id = 'tow:1', kind = 'tow', cargoName = 'Tow a broken-down car', tow = { class = 'light', cars = { 'covet' }, wrecks = { 'front' }, borrow = true },
  from = { id = 'tow:1', n = 'Roadside', g = { 50, 14 } }, to = { id = 'garage:1', n = 'Workshop', g = { 50.1, 14.1 } }, passenger = nil,
  pay = 300, km = 12, paymentId = 'x' }
local tow = assert(P.descriptor('trucking', towJob))
assert(tow.kind == 'tow' and tow.convoyable == true and tow.summary.requirements == 'Tow hitch')
assert(tow.summary.title == 'Tow a broken-down car' and tow.summary.pay == 300 and tow.summary.distanceKm == 12)
assert(tow.job.tow.class == 'light' and tow.job.paymentId == nil)
local function towReq(class) local j = {}; for k, v in pairs(towJob) do j[k] = v end; j.tow = { class = class, cars = { 'covet' } }; return assert(P.descriptor('trucking', j)).summary.requirements end
assert(towReq('small') == 'Tow hitch, small car trailer' and towReq('heavy') == 'Tractor, flatbed' and towReq('odd') == 'Tow hitch')
-- taxi claims never carry a convoy id; tow claims can
local cj = assert(P.claimJob('7', taxiJob))
assert(cj.coop.boardId == '7' and cj.coop.convoyId == nil and cj.id == 'taxi:address:1>sight:2:coop:7')
local tj = assert(P.joinJob('c3', towJob))
assert(tj.coop.convoyId == 'c3' and tj.coop.boardId == nil and tj.id == 'tow:1:convoy:c3' and tj.paymentId == nil)
print('coop-adapters task1 ok')
```

- [ ] **Step 2: Run to verify failure**

Run: `node "$env:TEMP\opencode\run-coop.cjs" "C:/Users/PC/cargo-earth-coop/tests/coop-adapters.lua"`
Expected: FAIL — `P.descriptor('taxi', ...)` returns nil.

- [ ] **Step 3: Implement in `coop_protocol.lua` `P.descriptor(mode, job)`**

Keep the existing `courier`/`trucking`/`unsupported` guard and `companyShift`/`haul.pool` rejection first. After building `clean = sanitize(job)` and the shared `from`/`to` point extraction:
- If `type(job.taxi) == 'table'`: kind `'taxi'`, `convoyable = false`, `reqs = 'Taxi, ' .. tostring(math.floor(tonumber(job.taxi.people) or 1)) .. ((tonumber(job.taxi.people) or 1) == 1 and ' seat' or ' seats')`.
- Else if `type(job.tow) == 'table'`: kind `'tow'`, `convoyable = true`, `reqs` table by `job.tow.class`: `light -> 'Tow hitch'`, `small -> 'Tow hitch, small car trailer'`, `heavy -> 'Tractor, flatbed'`, fallback `'Tow hitch'`.
- Else: existing courier (`'Any car'`) / trucking (`'Truck' .. (trailer and ' / ' .. trailer or '')`) with `convoyable = true`.
Return the existing shape `{ kind = kind, convoyable = convoyable, summary = { title, cargoLabel, from, to, pay, distanceKm, requirements }, job = clean }`. `title` stays `tostring(job.cargoName or job.cargo or 'Job')`.

- [ ] **Step 4: Register the test in `tests/run.cjs`**

After the `tests/coop-loopback.lua` line insert:

```js
run(`CARGO_EARTH_ROOT = ${JSON.stringify(base)}`, 'test-root')
run(fs.readFileSync('tests/coop-adapters.lua', 'utf8'), 'tests/coop-adapters.lua')
```

- [ ] **Step 5: Run the fast test, then the full suite, then commit**

Run: `node "$env:TEMP\opencode\run-coop.cjs" "C:/Users/PC/cargo-earth-coop/tests/coop-adapters.lua"` → `coop-adapters task1 ok`.
Run: `npm test` → exit 0.
Commit: `git add mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua tests/coop-adapters.lua tests/run.cjs && git commit -m "feat(coop): taxi and tow offer descriptors"`

---

### Task 2: Client publishes taxi and tow offers

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` (`coop.publishOffers`)
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (`M.phoneAction` `coopRefresh` gate)
- Test: `tests/coop-adapters.lua` (append task2 block), `tests/run.cjs` (source check regex)

**Interfaces:**
- Consumes: Task 1 descriptors; fake BeamMP globals pattern from `tests/coop-convoy.lua` task5 blocks.
- Produces: `publishOffers()` publishes when `S.mode` is `'courier'`, `'trucking'` or `'taxi'`; in `'trucking'` tow offers publish as kind `tow` (automatically through `P.descriptor`). `coopRefresh` allows regenerating/ publishing in taxi mode when no job is active.

- [ ] **Step 1: Append failing client tests to `tests/coop-adapters.lua`**

Reuse the fake environment pattern from the `tests/coop-convoy.lua` task5a block (fake `jsonEncode`/`jsonDecode`, `TriggerServerEvent`, `AddEventHandler`, fresh `package.loaded['cargoEarth/coop'] = nil`, fake core/state, welcome message with `rev`, `serverId`, `board = {}`, `convoys = {}`, `online = {}`, `config = {}`). Assert:
- In `S.mode = 'taxi'` with `S.offers = { taxiJob, taxiJob2 }` and `coop` welcomed, `coop.publishOffers()` sends one `ceCoopBoardPublish` whose `offers` has 2 taxi descriptors with `kind == 'taxi'` and `convoyable == false`.
- In `S.mode = 'trucking'` with `S.offers = { towJob }`, publish sends a descriptor with `kind == 'tow'` and `convoyable == true`.
- In `S.mode = 'bus'` publish sends `{ offers = {} }`.
- `coop.fakeCore.takeJob` receives a claimed taxi job via the existing claim-result path (claim result `{ boardId = '5', ok = true, job = taxiJob }` without `convoyId`): takeJob called once with `job.id == taxiJob.id .. ':coop:5'` and `job.coop.boardId == '5'`.
Print `coop-adapters task2 ok`.

- [ ] **Step 2: Run to verify failure**

Expected: FAIL — taxi publish sends empty offers.

- [ ] **Step 3: Implement**

`coop.lua` `publishOffers`: change the mode condition to `if (mode == 'courier' or mode == 'trucking' or mode == 'taxi') and type(S.offers) == 'table' then`.
`core.lua` `coopRefresh` gate: replace `(S.mode == 'courier' or S.mode == 'trucking')` with `(S.mode == 'courier' or S.mode == 'trucking' or (S.mode == 'taxi' and not S.job))` (keep `not S.parts`, `not S.career.employment`, `not S.trailerOffersWait`, `M.generate()` and `M.coop.publishOffers()`).
In `tests/run.cjs` co-op phone hook block add: `if (!/a == 'coopRefresh'[\s\S]{0,500}?S\.mode == 'taxi'/.test(src)) throw new Error('coopRefresh must allow taxi mode')` next to the existing generate regex.

- [ ] **Step 4: Run fast test + `node tests/phone.cjs`, then full suite + commit**

Commit: `git add mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua tests/coop-adapters.lua tests/run.cjs && git commit -m "feat(coop): publish taxi and tow offers to the shared board"`

---

### Task 3: Injecting a claimed taxi ride switches mode first

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (`M.takeJob`)
- Test: `tests/run.cjs` source assertion block

**Interfaces:**
- Consumes: `M.setMode(m)` (core), `takeJob(j)` local.
- Produces: `M.takeJob(j)` calls `M.setMode('taxi')` when `type(j) == 'table' and j.taxi and S.mode ~= 'taxi' and not S.job and not S.career.employment` before invoking `takeJob(j)`; returns `#S.orders > n` as before.

- [ ] **Step 1: Add failing source assertion in `tests/run.cjs`**

In a new block after the phone-hook block:

```js
{
  const src = fs.readFileSync('mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua', 'utf8')
  if (!/function M\.takeJob\(j\)\s*\n\s*if type\(j\) == 'table' and j\.taxi and S\.mode ~= 'taxi' and not S\.job and not S\.career\.employment then M\.setMode\('taxi'\) end/.test(src)) {
    throw new Error('M.takeJob must switch to taxi mode before injecting a claimed taxi ride')
  }
  console.log('Co-op taxi injection: claimed taxi rides switch work mode first')
}
```

- [ ] **Step 2: Run to verify failure**

Run: `node tests/run.cjs` (or run the phone test if it evaluates run.cjs; full run needed) → FAIL with `M.takeJob must switch to taxi mode`.

- [ ] **Step 3: Implement in `core.lua` `M.takeJob`**

```lua
function M.takeJob(j)
  if type(j) == 'table' and j.taxi and S.mode ~= 'taxi' and not S.job and not S.career.employment then M.setMode('taxi') end
  local n = #S.orders
  takeJob(j)
  return #S.orders > n
end
```

Do not add any top-level `local`.

- [ ] **Step 4: Full suite + commit**

Run: `npm test` → exit 0.
Commit: `git add mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua tests/run.cjs && git commit -m "feat(coop): switch to taxi mode when injecting a claimed ride"`

---

### Task 4: Two-client loopback for taxi and tow

**Files:**
- Test: `tests/coop-loopback.lua` (append scenario 11, before its final `print('coop-loopback ok')`)

**Interfaces:**
- Consumes: the loopback harness already in `tests/coop-loopback.lua` (two/three fresh coop clients, real `CE.newRuntime`, queue transport, fake core `takeJob`/`generate`). Read the existing scenarios before appending and reuse their helper functions.
- Produces: tests only.

- [ ] **Step 1: Add scenario 11 (taxi is solo, tow convoys work)**

Using the existing loopback helpers:
1. Client A with `S.mode = 'taxi'`, `S.offers = { taxiJob }`; A welcomed with a server runtime; A calls `A.coop.publishOffers()`, flush. Assert the broadcast board has one offer `kind == 'taxi'`, `convoyable == false`.
2. Client B (welcomed) calls `B.coop.take(boardId)`, flush. Assert B's fake core `takeJob` got the taxi job with `id == taxiJob.id .. ':coop:' .. boardId`, server has NO new convoy (`#server.state.convoys` unchanged from before the claim), B's claim result `convoyId` is nil, and a third client C has no convoy to join.
3. Client A (back in `S.mode = 'trucking'`, `S.offers = { towJob }`) publishes; flush. Client B claims the tow offer; assert server created a convoy with `leaderJob.tow.class == 'light'`, B's `takeJob` got `':coop:'` id with `coop.convoyId` set.
4. Client C joins that convoy (`C.coop.joinConvoy(convoyId)`), flush; assert C's fake core `takeJob` received a job with `id == towJob.id .. ':convoy:' .. convoyId`, `coop.convoyId == convoyId`, `coop.boardId == nil`, and `job.paymentId == nil`, and that mutating C's copy (e.g. `job.tow.borrow = true; job.pay = 1`) does not change the server's convoy `leaderJob` or A's original `S.offers[1]`.
Print `coop-loopback scenario11 ok` (keep the final `print('coop-loopback ok')` last).

- [ ] **Step 2: Run the loopback test**

Run: `node "$env:TEMP\opencode\run-coop.cjs" "C:/Users/PC/cargo-earth-coop/tests/coop-loopback.lua"` → prints scenario11 ok and `coop-loopback ok`. If the scenario exposes a product bug, fix it in the owning file (server/coop/protocol) and note the ruling in the ledger; if it is a test-harness assumption, fix the test.

- [ ] **Step 3: Full suite + commit**

Run: `npm test` → exit 0.
Commit: `git add tests/coop-loopback.lua [any fixed product file] && git commit -m "test(coop): taxi solo claim and tow convoy loopback"`

---

### Task 5: README and full verification

**Files:**
- Modify: `coop/README.md`

**Interfaces:**
- Consumes: everything above.
- Produces: documentation only.

- [ ] **Step 1: Update `coop/README.md`**

- What co-op is now: shared board covers courier, trucking/freight (incl. special/heavy), tow, and taxi; convoyable = courier/trucking/tow, taxi is not joinable.
- Taxi rules: claiming a taxi ride switches your work mode to Taxi first (needs taxi eligibility and enough seats); no convoy.
- Tow rules: requirement labels `Tow hitch`, `Tow hitch, small car trailer`, `Tractor, flatbed`; a claimer without a tow trailer gets the borrowed-trailer legs added locally, the board copy stays unchanged for convoy joiners.
- Bus/coach and company-shift shifts stay personal and are not published (helper line data + depot loaner swap, not self-contained job payloads).
- Tests section: mention `tests/coop-adapters.lua` and the new loopback scenario 11.
- Update the "Known phase-1/2 limitations" list accordingly.

- [ ] **Step 2: Full verification**

Run: `npm test` → exit 0 (a flake in stock `tests/career.lua` live-map test may require a rerun; note it if it happens).
Run: `git status --short` → only intended files changed/untracked.

- [ ] **Step 3: Commit**

`git add coop/README.md && git commit -m "docs(coop): phase 3 taxi and tow board notes"`

---

## Self-Review Notes

- Spec coverage for phase 3: taxi adapter on the board (Tasks 1, 2, 3), tow adapter with convoyable true and requirement labels (Tasks 1, 2, 4), special/heavy freight already travel as `trucking` descriptors from `S.offers`; per-kind requirement labels (Task 1); taxi not joinable (Tasks 1, 4); bus/coach/company shifts explicitly deferred as personal with the spec §14 reason (Global Constraints, README). Server unchanged (phase 2 already supports any kind string and per-offer `convoyable`).
- Review Focus tests live in: Task 1 (taxi `convoyable=false`, tow classes, claims/join), Task 4 (taxi claim creates no convoy, tow convoy join clone isolation and local mutation not leaking to server/A).
- Manual in-game validation still required for taxi mode switch after claim (mode UI, taxi eligibility hint, passengers boarding) and tow borrowing when claimer has no trailer.
