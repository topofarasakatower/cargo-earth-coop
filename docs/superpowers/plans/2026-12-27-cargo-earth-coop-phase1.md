# Cargo Earth Co-op — Phase 1 (Foundation + Shared Dispatch Board) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a shared dispatch board for courier and trucking jobs: two BeamMP/Earth players see each other's job offers, one player takes an offer and everyone else sees it taken, while both players' Cargo Earth careers, wallets and saves stay personal and unchanged.

**Architecture:** A single-file BeamMP server plugin (`coop/server/CargoEarthCoop/main.lua`, Lua 5.3) owns the board state (`offers` with full self-contained job payloads), answers JSON events over BeamMP, and persists atomically to `Resources/Server/CargoEarthCoop/data/state.json` (+ `.bak`). On the client, two new modules in the existing mod (`cargoEarth/coop_protocol.lua` pure helpers, `cargoEarth/coop.lua` session) hand-shake with the plugin, publish offers from the stock generator, inject a claimed job through the stock take path (`M.takeJob`), and close the board entry when the job ends. Without BeamMP or without the plugin, everything is a no-op and the mod behaves like stock Cargo Earth. Convoys, taxi/bus/coach/tow adapters, bundling and in-game acceptance belong to later phases.

**Tech Stack:** Lua 5.3 (server plugin), BeamNG Lua + existing Cargo Earth modules (client), fengari 0.1.5 in Node (tests), plain JS phone UI (`mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`), BeamMP `MP.*` / `TriggerServerEvent` / `AddEventHandler` APIs, BeamNG globals `jsonEncode` / `jsonDecode`.

**Spec:** `docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md` (revision 2, approved). Phase 1 covers spec §3 (G1, G2 partially, G4, G5), §4, §5 (board parts), §6.1–6.2 (board events; no convoy events yet), §6.3 (courier + trucking adapters), §8, §9, §10 (phone), §12 (phase 1, phase 4 deferred), §13 (phase 1 parts).

## Global Constraints

- Patched mod version: `0.15.0-coop.1` (set `M.VERSION` in `core.lua` and `coop.VERSION`), protocol `proto = 1`; server config `addon = '0.15.0-coop.1'`.
- Personal career is untouched: no changes to money, ledger, expenses, garage, home, firm, vehicles, progress, saves format, or any stock rule. The only new data in a personal save is optional `job.coop = { boardId = <string> }` on an active job.
- No product behavior changes in single-player or on servers without the plugin: the client strictly no-ops when BeamMP globals are absent or the handshake is refused/unanswered.
- Server plugin uses only BeamMP-provided globals (`MP.*`, `Util.JsonEncode/JsonDecode`), standard Lua 5.3, and `io`/`os` for files; no BeamNG-only APIs.
- MIT license of `themazzy/cargo-earth` preserved; the fork is documented as modified Cargo Earth.
- All tests run through `npm test` (`node tests/run.cjs`) after `npm install`; the existing suite must stay green after every task.
- All BeamMP event names use the `ceCoop` prefix; every message is a JSON string.
- Never answer with a different protocol: unknown/mismatched `proto` or `addon` gets `ceCoopRefused` and the client stays single-player with no retry loop.

## Review Focus

1. A job payload containing a function, userdata or cyclic reference is published → `jsonEncode` must never break; the adapter sanitizes payloads before sending.
2. In co-op a publisher still receives the stock incoming-order ring locally (`S.phone.incoming`) and can accept its own offer while another player claims it from the board → double-take; co-op mode must suppress the stock ring and only accept through the board.
3. Claim → close races and retries (double claim, repeated close, claim after TTL expiry, claim by same player twice) → exactly one owner, no duplicate/lost job injection, idempotent results.
4. A large offer/job payload (hundreds of destinations, bundles) exceeds the event size limit → publish is rejected with a clear client-side notice and the board stays intact.
5. A save made in co-op with `job.coop` metadata is loaded in single-player and saved again, or a stock save is loaded in co-op → validation passes both ways, no career corruption, missing/unknown `coop` field tolerated.
6. Server without the plugin / stock Earth server / BeamMP not loaded / wrong mod version → client sends at most a polite periodic hello, shows the right phone status, never errors or loops, and stock single-player continues.
7. `state.json` is corrupt or truncated → server falls back to `state.json.bak`; both invalid → server logs and starts with an empty board without crashing.
8. Player holds a claimed job offline past the claim TTL (offer removed on server) and rejoins → active local job still works and pays normally; closing the board entry is an idempotent no-op; the job is marked expired locally.
9. Player disconnects with an active claimed job and reconnects within the TTL → board still shows the offer claimed by them; board does not re-open it.

---

## File Structure

| File | Responsibility |
|---|---|
| `coop/server/CargoEarthCoop/main.lua` (new) | Entire server plugin in one file: `CE` module (config, pure state ops, store, runtime, `install(MP, Util)` wiring). Ships by copying this one file into `Resources/Server/CargoEarthCoop/main.lua`. |
| `coop/README.md` (new) | Host/player install notes for phase 1 testers, protocol summary, config keys, reset instructions, open items for phase 2. |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua` (new) | Pure helpers: offer descriptor builder, JSON-safe deep copy (`sanitize`), claimed-job builder (`claimJob`). |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` (new) | Client session: BeamMP availability, handlers, handshake, board projection, publish, claim/inject, job close hooks, phone state. |
| `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (modify) | Require + setup `coop`, tick, world-ready, unload, `M.takeJob`, phoneTick co-op branch, close hooks in `finishDelivery`/`M.cancel`/`M.spoil`, `phoneState().coop`, `phoneAction` `coopTake`, version bump. |
| `mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js` (modify) | Co-op card + shared offers list in the Work/orders tab. |
| `tests/coop-server.lua` (new) | Server unit + runtime + loopback tests in Lua (fengari). |
| `tests/coop-client.lua` (new) | Client protocol + session tests with fake BeamMP globals and a fake core. |
| `tests/run.cjs` (modify) | Runs `tests/coop-server.lua` and `tests/coop-client.lua` via the existing `run(source, name)` helper, after the module compile loop. |
| `tests/phone.cjs` (modify) | Extend phone UI tests for the co-op block. |

### Contract summary (all tasks use these exact names)

Server (`require`-able module `coop/server/CargoEarthCoop/main.lua`, returns table `CE`):

- Config defaults: `{ proto=1, addon='0.15.0-coop.1', offerTtlSeconds=600, claimOfflineTtlSeconds=1800, sweepIntervalMs=5000, maxOffersPerPublisher=30, maxPublishBytes=65536, stateFile='Resources/Server/CargoEarthCoop/data/state.json' }`.
- State: `{ schema=1, serverId=<hex>, rev=<int>, seq=<int>, offers={<offer>...} }`; offer = `{ boardId=<string>, kind=<string>, convoyable=<bool>, summary=<table>, job=<table>, publishedBy=<string key>, publishedByName=<string>, state='open'|'claimed', claimedBy?, claimedByName?, claimedAt?, publishedAt=<int>, expiresAt=<int> }`.
- Pure ops (all take `now`, `cfg`; none touch MP/io):
  - `CE.newState(serverId)`
  - `CE.summaryView(st)` → array of `{boardId, kind, convoyable, summary, publishedBy, publishedByName, state, claimedBy, claimedByName, claimedAt, publishedAt, expiresAt}` (no `job`).
  - `CE.publish(st, key, name, descs, now, cfg)` → `true` | `nil, err` (`'bad_request'|'too_many'|'bad_descriptor'`). `descs` = array of `{kind, convoyable?, summary, job}`.
  - `CE.claim(st, key, name, boardId, now, cfg)` → `true, job` | `nil, err` (`'gone'|'taken'|'expired'`). Same-claimer retry returns `true, job`.
  - `CE.close(st, key, boardId, outcome, now, cfg)` → `true` | `nil, err` (`'not_yours'`). `'canceled'` reopens with refreshed TTL; `'delivered'|'failed'` removes; unknown `boardId` → `true`.
  - `CE.sweep(st, now, cfg, offlineSince)` → `changed:boolean`.
  - `CE.playerKey(name, ip)` → hex FNV-1a 32 string of `tostring(ip or '') .. '|' .. tostring(name or '')`.
- Store: `CE.saveState(fs, path, st, encode)` → `ok, err`; `CE.loadState(fs, path, decode)` → `st | nil, source` (`'main'|'bak'|nil`). `fs = {read(path)->string|nil, write(path,str)->bool, remove(path), rename(from,to)->bool}`.
- Runtime: `CE.newRuntime(env)` where `env = { mp=<MP table>, util={JsonEncode,JsonDecode}, fs=<fs>, now=<function()->int>, statePath=<string>, config=<optional overrides>, log=<function> }`. Runtime methods (take/return plain Lua tables or strings; outgoing JSON encoded by runtime via `env.util.JsonEncode`):
  - `rt:boot()` — load state (fallback/empty), returns `ok`; logs failures.
  - `rt:onHello(pid, data)`, `rt:onBoardPublish(pid, data)`, `rt:onBoardClaim(pid, data)`, `rt:onBoardClose(pid, data)`, `rt:onDisconnect(pid)`, `rt:onSweep()`.
  - `rt.state` (current state), `rt.sessions` (pid → `{key, name}`), `rt.offlineSince` (key → int).
- Wiring: global functions `CE_onHello(pid, data)`, `CE_onBoardPublish(pid, data)`, `CE_onBoardClaim(pid, data)`, `CE_onBoardClose(pid, data)`, `CE_onDisconnect(pid, data)`, `CE_onSweep(pid, data)`; `CE.install(MP, Util, opts)` creates the runtime, calls `boot()`, registers events `ceCoopHello`, `ceCoopBoardPublish`, `ceCoopBoardClaim`, `ceCoopBoardClose`, `onPlayerDisconnect`, timer event `ceCoopSweep` with `MP.CreateEventTimer('ceCoopSweep', cfg.sweepIntervalMs)`. At file load: `if rawget(_G,'MP') and rawget(_G,'MP').RegisterEvent and rawget(_G,'Util') then CE.install(MP, Util) end`.

Wire messages (JSON objects):

- C→S `ceCoopHello`: `{proto=1, addon='0.15.0-coop.1'}` → S→C `ceCoopWelcome {proto, serverId, playerKey, rev, board=<summaryView>, online={{key,name}...}, config={offerTtlSeconds, maxOffersPerPublisher}}` or `ceCoopRefused {reason='version'|'config'}`.
- C→S `ceCoopBoardPublish {offers={desc...}}` → broadcast to all welcomed sessions `ceCoopBoard {rev, board=<summaryView>, online={{key,name}...}}`.
- C→S `ceCoopBoardClaim {boardId}` → to requester only `ceCoopClaimResult {boardId, ok=true, job=<full job>}` or `{boardId, ok=false, err='gone'|'taken'|'expired'|'bad_request'|'too_large'}`; on success also broadcast `ceCoopBoard`.
- C→S `ceCoopBoardClose {boardId, outcome}` → broadcast `ceCoopBoard` when state changed (no per-request reply).
- Any board change or join/leave broadcasts `ceCoopBoard` to every welcomed session.

Client:

- `coop.VERSION = '0.15.0-coop.1'`, `coop.PROTO = 1`.
- `coop.setup(core, state, deps)` where `deps = { inOwnCar = function() -> bool }`.
- `coop.active()` → bool, `coop.available()` → bool, `coop.tick(dt)`, `coop.onWorldReady()`, `coop.reset()`, `coop.publishOffers()`, `coop.phoneTick()`, `coop.take(boardId)`, `coop.onJobEnded(job, outcome)`, `coop.phoneState()` → nil | table.
- `coop_protocol.descriptor(mode, job)` → `desc | nil, err`; `coop_protocol.claimJob(boardId, job)` → copy with `coop={boardId=<boardId>}`, id `..':coop:'..boardId`, no `paymentId`/`startedAt`; `coop_protocol.sanitize(value)` → JSON-safe deep copy.

---

### Task 1: Fork workspace, baseline green, branch

**Files:**
- Existing temp clone `%TEMP%\cargo-earth-check` → `C:\Users\PC\cargo-earth-coop`
- Commit: `docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md`, `docs/superpowers/plans/2026-12-27-cargo-earth-coop-phase1.md`

**Interfaces:**
- Consumes: nothing.
- Produces: git repo at `C:\Users\PC\cargo-earth-coop` on branch `coop-phase1`, `node_modules` installed, `npm test` green.

- [ ] **Step 1: Copy the upstream clone (including `.git`) into the project folder, keeping existing docs**

```powershell
robocopy "$env:TEMP\cargo-earth-check" "C:\Users\PC\cargo-earth-coop" /E /NFL /NDL /NJH /NJS
Set-Location "C:\Users\PC\cargo-earth-coop"
git rev-parse --show-toplevel   # must print C:/Users/PC/cargo-earth-coop
git status --short
```

- [ ] **Step 2: Install dev dependency and run the baseline suite**

```powershell
npm install
npm test
```

Expected: suite passes (existing Cargo Earth tests). If `npm install` has no network, set `FENGARI_PATH` to an existing fengari install; otherwise stop and report.

- [ ] **Step 3: Commit docs on a feature branch**

```powershell
git checkout -b coop-phase1
git add docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md docs/superpowers/plans/2026-12-27-cargo-earth-coop-phase1.md
git commit -m "docs: co-op shared board design and phase 1 plan"
```

---

### Task 2: Server state — board publish (pure)

**Files:**
- Create: `coop/server/CargoEarthCoop/main.lua`
- Create: `tests/coop-server.lua`
- Modify: `tests/run.cjs` (add the two co-op test files to the run list)

**Interfaces:**
- Consumes: nothing.
- Produces: `CE.newState`, `CE.summaryView`, `CE.publish`, `CE.playerKey` (module returns `CE`; global `CE` assigned for BeamMP wiring later); test helper `loadCoopServer()` in `tests/coop-server.lua`.

- [ ] **Step 1: Write the failing test**

In `tests/coop-server.lua` (written as a chunk run by `run()` in `run.cjs`, same style as existing Lua tests; plain `assert(cond, msg)` + final `print('coop-server ok')`):

```lua
local base = (os.getenv and os.getenv('CARGO_EARTH_ROOT')) or '.'
-- tests/run.cjs sets CARGO_EARTH_ROOT to the repo root; fallback: adjust package.path
package.path = package.path .. ';' .. base .. '/coop/server/CargoEarthCoop/?.lua'
local CE = require('main')

local function offer(i)
  return { kind = 'courier', convoyable = true,
    summary = { title = 'Order ' .. i, from = { lat = 50.0, lon = 14.0, name = 'A' },
                to = { lat = 50.1, lon = 14.1, name = 'B' }, pay = 100 + i, distanceKm = 2 },
    job = { id = 'j' .. i, kind = 'food', pay = 100 + i } }
end
local cfg = { offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, maxOffersPerPublisher = 30 }

local st = CE.newState('srv1')
assert(st.schema == 1 and st.rev == 0 and st.seq == 0 and #st.offers == 0)
assert(CE.publish(st, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg) == true)
assert(#st.offers == 2 and st.rev == 1)
local v = CE.summaryView(st)
assert(#v == 2 and v[1].boardId == '1' and v[1].job == nil and v[1].summary.pay == 101)
assert(v[1].publishedByName == 'Alice' and v[1].state == 'open' and v[1].expiresAt == 1600)
-- republish replaces own open offers
assert(CE.publish(st, 'kA', 'Alice', { offer(3) }, 1010, cfg) == true)
assert(#st.offers == 1 and st.offers[1].boardId == '3' and st.seq == 3 and st.rev == 2)
-- claimed offers by others survive someone else's publish (marked claimed directly; CE.claim arrives in Task 3)
for _, o in ipairs(st.offers) do if o.boardId == '3' then o.state = 'claimed'; o.claimedBy = 'kB'; o.claimedByName = 'Bob' end end
assert(CE.publish(st, 'kA', 'Alice', { offer(4) }, 1030, cfg) == true)
local ids = {}
for _, o in ipairs(st.offers) do ids[o.boardId] = o end
assert(ids['3'] and ids['4'] and ids['3'].state == 'claimed' and #st.offers == 2)
-- validation
assert(select(2, CE.publish(st, 'kA', 'Alice', 'nope', 1040, cfg)) == 'bad_request')
assert(select(2, CE.publish(st, 'kA', 'Alice', { { kind = '', summary = {}, job = {} } }, 1040, cfg)) == 'bad_descriptor')
assert(select(2, CE.publish(st, 'kA', 'Alice', { { kind = 'courier', summary = 'x', job = {} } }, 1040, cfg)) == 'bad_descriptor')
local many = {}
for i = 1, 31 do many[i] = offer(i) end
assert(select(2, CE.publish(st, 'kA', 'Alice', many, 1040, cfg)) == 'too_many')
assert(#st.offers == 2) -- unchanged after rejected publish
-- deterministic player key, ip not visible
local k1, k2, k3 = CE.playerKey('Alice', '10.0.0.1'), CE.playerKey('Bob', '10.0.0.1'), CE.playerKey('Alice', '10.0.0.1')
assert(k1 == k3 and k1 ~= k2 and #k1 == 8 and not k1:find('10.0.0.1', 1, true))
print('coop-server task2 ok')
```

- [ ] **Step 2: Wire tests into the runner and verify it fails**

In `tests/run.cjs`, set on the fengari global table before running co-op tests: `lua.lua_pushstring(L, base); lua.lua_setglobal(L, to_luastring('CARGO_EARTH_ROOT'))` (or simpler `lua.lua_getglobal`/`lua_setglobal` equivalent), then execute `tests/coop-server.lua` with `run(fs.readFileSync('tests/coop-server.lua','utf8'), '@tests/coop-server.lua')`. Also add `tests/coop-client.lua` to the same list (create an empty placeholder file in Task 7 if needed — or add only server file now and add client later in Task 7).

Run: `npm test` — Expected: FAIL (module `main` not found).

- [ ] **Step 3: Implement module skeleton + publish**

`coop/server/CargoEarthCoop/main.lua` structure (single file, returns `CE`; all later tasks add sections to this file):

```lua
-- CargoEarthCoop: shared dispatch board for Cargo Earth co-op (BeamMP server plugin, Lua 5.3).
local CE = {}
CE.config = {
  proto = 1, addon = '0.15.0-coop.1',
  offerTtlSeconds = 600, claimOfflineTtlSeconds = 1800, sweepIntervalMs = 5000,
  maxOffersPerPublisher = 30, maxPublishBytes = 65536,
  stateFile = 'Resources/Server/CargoEarthCoop/data/state.json',
}
local function merge(dst, src) if type(src) == 'table' then for k, v in pairs(src) do dst[k] = v end end return dst end

function CE.newState(serverId)
  return { schema = 1, serverId = serverId or 'srv', rev = 0, seq = 0, offers = {} }
end

local function summaryOf(o)
  return { boardId = o.boardId, kind = o.kind, convoyable = o.convoyable, summary = o.summary,
    publishedBy = o.publishedBy, publishedByName = o.publishedByName, state = o.state,
    claimedBy = o.claimedBy, claimedByName = o.claimedByName, claimedAt = o.claimedAt,
    publishedAt = o.publishedAt, expiresAt = o.expiresAt }
end
function CE.summaryView(st)
  local out = {}
  for i, o in ipairs(st.offers) do out[i] = summaryOf(o) end
  return out
end

local function validDesc(d)
  if type(d) ~= 'table' then return false end
  if type(d.kind) ~= 'string' or d.kind == '' then return false end
  if type(d.summary) ~= 'table' or type(d.job) ~= 'table' then return false end
  if d.convoyable ~= nil and type(d.convoyable) ~= 'boolean' then return false end
  return true
end

function CE.publish(st, key, name, descs, now, cfg)
  if type(descs) ~= 'table' then return nil, 'bad_request' end
  if #descs > cfg.maxOffersPerPublisher then return nil, 'too_many' end
  for _, d in ipairs(descs) do if not validDesc(d) then return nil, 'bad_descriptor' end end
  local kept = {}
  for _, o in ipairs(st.offers) do
    if not (o.publishedBy == key and o.state == 'open') then kept[#kept + 1] = o end
  end
  for _, d in ipairs(descs) do
    st.seq = st.seq + 1
    kept[#kept + 1] = { boardId = tostring(st.seq), kind = d.kind, convoyable = d.convoyable == true,
      summary = d.summary, job = d.job, publishedBy = key, publishedByName = name,
      state = 'open', publishedAt = now, expiresAt = now + cfg.offerTtlSeconds }
  end
  st.offers = kept
  st.rev = st.rev + 1
  return true
end

-- 32-bit FNV-1a hex of ip|name (ip never sent to clients)
function CE.playerKey(name, ip)
  local s = tostring(ip or '') .. '|' .. tostring(name or '')
  local h = 2166136261
  for i = 1, #s do
    h = h ~ s:byte(i)
    h = (h * 16777619) & 0xffffffff
  end
  return string.format('%08x', h)
end

_G.CE = CE
if rawget(_G, 'MP') and rawget(_G, 'MP').RegisterEvent and rawget(_G, 'Util') then
  -- CE.install(MP, Util) added in Task 5
end
return CE
```

- [ ] **Step 4: Run tests to verify pass**

Run: `npm test` — Expected: PASS, including `coop-server` test output.

- [ ] **Step 5: Commit**

```powershell
git add coop/server/CargoEarthCoop/main.lua tests/coop-server.lua tests/run.cjs
git commit -m "feat(coop): server board state and publish op"
```

---

### Task 3: Server state — claim, close, sweep

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Modify: `tests/coop-server.lua`

**Interfaces:**
- Consumes: `CE.newState`, `CE.publish` from Task 2.
- Produces: `CE.claim(st, key, name, boardId, now, cfg)`, `CE.close(st, key, boardId, outcome, now, cfg)`, `CE.sweep(st, now, cfg, offlineSince)`.

- [ ] **Step 1: Write failing tests** (append to `tests/coop-server.lua` before the final print; move final print to the end):

```lua
-- claim / close / sweep
local s2 = CE.newState('srv2')
CE.publish(s2, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)   -- boards 1, 2
local ok, job = CE.claim(s2, 'kB', 'Bob', '1', 1010, cfg)
assert(ok == true and job.id == 'j1' and job.pay == 101)
local own = s2.offers[1]
assert(own.state == 'claimed' and own.claimedBy == 'kB' and own.claimedByName == 'Bob' and own.claimedAt == 1010)
-- second claimer loses
local ok2, err2 = CE.claim(s2, 'kA', 'Alice', '1', 1011, cfg)
assert(ok2 == nil and err2 == 'taken')
-- same claimer retry is idempotent and gets the job again
local ok3, job3 = CE.claim(s2, 'kB', 'Bob', '1', 1012, cfg)
assert(ok3 == true and job3.id == 'j1')
-- gone
local okG, errG = CE.claim(s2, 'kB', 'Bob', '999', 1013, cfg)
assert(okG == nil and errG == 'gone')
-- expired open offer is removed on claim attempt
local s3 = CE.newState('srv3')
CE.publish(s3, 'kA', 'Alice', { offer(1) }, 1000, cfg)  -- expires 1600
local okE, errE = CE.claim(s3, 'kB', 'Bob', '1', 1601, cfg)
assert(okE == nil and errE == 'expired' and #s3.offers == 0)
-- claim on summary-wrapped boardId stays string; numeric boardId accepted
local s3b = CE.newState('srv3b')
CE.publish(s3b, 'kA', 'Alice', { offer(1) }, 1000, cfg)
assert(CE.claim(s3b, 'kB', 'Bob', 1, 1010, cfg) == true)

-- close: not yours
local s4 = CE.newState('srv4')
CE.publish(s4, 'kA', 'Alice', { offer(1), offer(2) }, 1000, cfg)
CE.claim(s4, 'kB', 'Bob', '1', 1010, cfg)
assert(select(2, CE.close(s4, 'kA', 'Alice', '1', 'delivered', 1020, cfg)) == 'not_yours')
-- close canceled reopens with refreshed TTL and keeps job
assert(CE.close(s4, 'kB', 'Bob', '1', 'canceled', 1030, cfg) == true)
local o1 = s4.offers[1]
assert(o1.state == 'open' and o1.claimedBy == nil and o1.expiresAt == 1630 and o1.job.id == 'j1')
-- close delivered removes; closing again is an idempotent no-op
CE.claim(s4, 'kA', 'Alice', '1', 1040, cfg)
assert(CE.close(s4, 'kA', 'Alice', '1', 'delivered', 1050, cfg) == true)
assert(#s4.offers == 1 and s4.offers[1].boardId == '2')
assert(CE.close(s4, 'kA', 'Alice', '1', 'delivered', 1051, cfg) == true)
assert(CE.close(s4, 'kA', 'Alice', '999', 'failed', 1052, cfg) == true)
-- failed also removes
CE.claim(s4, 'kB', 'Bob', '2', 1060, cfg)
assert(CE.close(s4, 'kB', 'Bob', '2', 'failed', 1070, cfg) == true)
assert(#s4.offers == 0)

-- sweep: remove expired open, keep fresh claimed, release offline claims past TTL
local s5 = CE.newState('srv5')
CE.publish(s5, 'kA', 'Alice', { offer(1), offer(2), offer(3) }, 1000, cfg) -- expires 1600
CE.claim(s5, 'kB', 'Bob', '1', 1010, cfg)
CE.claim(s5, 'kC', 'Cara', '2', 1010, cfg)
local changed = CE.sweep(s5, 1601, cfg, { kB = 500, kC = 1600 })
assert(changed == true)
-- board 3 expired; board 1 removed (Bob offline since 500 -> 1101s >= 1800? no: 1601-500=1101 < 1800 -> kept)
local left = {}
for _, o in ipairs(s5.offers) do left[o.boardId] = o end
assert(left['3'] == nil and left['1'] ~= nil and left['2'] ~= nil)
-- later Bob goes past offline TTL
assert(CE.sweep(s5, 2301, cfg, { kB = 500, kC = 1600 }) == true)
left = {}
for _, o in ipairs(s5.offers) do left[o.boardId] = o end
assert(left['1'] == nil and left['2'] ~= nil)  -- Cara online-ish (offlineSince 1600 -> 701 < 1800)
-- Cara reconnects: offlineSince cleared -> claim kept
assert(CE.sweep(s5, 5000, cfg, {}) == false and #s5.offers == 1)
-- sweep without claims: all open expired removed
local s6 = CE.newState('srv6')
CE.publish(s6, 'kA', 'Alice', { offer(1) }, 1000, cfg)
assert(CE.sweep(s6, 1500, cfg, {}) == false)
assert(CE.sweep(s6, 1700, cfg, {}) == true and #s6.offers == 0)
print('coop-server task3 ok')
```

- [ ] **Step 2: Run tests** — `npm test`; Expected: FAIL (`CE.claim` nil).

- [ ] **Step 3: Implement** in `main.lua` (before `_G.CE = CE`):

```lua
local function findOffer(st, boardId)
  local id = tostring(boardId)
  for i, o in ipairs(st.offers) do if o.boardId == id then return i, o end end
end
local function removeAt(st, i) table.remove(st.offers, i); st.rev = st.rev + 1 end

function CE.claim(st, key, name, boardId, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return nil, 'gone' end
  if o.state == 'claimed' then
    if o.claimedBy == key then return true, o.job end
    return nil, 'taken'
  end
  if now > o.expiresAt then removeAt(st, i); return nil, 'expired' end
  o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'claimed', key, name, now
  st.rev = st.rev + 1
  return true, o.job
end

function CE.close(st, key, boardId, outcome, now, cfg)
  local i, o = findOffer(st, boardId)
  if not o then return true end
  if o.claimedBy ~= key then return nil, 'not_yours' end
  if outcome == 'canceled' then
    o.state, o.claimedBy, o.claimedByName, o.claimedAt = 'open', nil, nil, nil
    o.expiresAt = now + cfg.offerTtlSeconds
    st.rev = st.rev + 1
    return true
  end
  removeAt(st, i)
  return true
end

function CE.sweep(st, now, cfg, offlineSince)
  offlineSince = offlineSince or {}
  local changed = false
  for i = #st.offers, 1, -1 do
    local o = st.offers[i]
    local drop = false
    if o.state == 'open' then
      drop = now > o.expiresAt
    else
      local off = offlineSince[o.claimedBy]
      drop = off ~= nil and (now - off) >= cfg.claimOfflineTtlSeconds
    end
    if drop then table.remove(st.offers, i); st.rev = st.rev + 1; changed = true end
  end
  return changed
end
```

- [ ] **Step 4: Run tests** — `npm test`; Expected: PASS.

- [ ] **Step 5: Commit**

```powershell
git add coop/server/CargoEarthCoop/main.lua tests/coop-server.lua
git commit -m "feat(coop): server claim, close and expiry sweep"
```

---

### Task 4: Server store — atomic save, `.bak` fallback

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Modify: `tests/coop-server.lua`

**Interfaces:**
- Consumes: `CE.newState`.
- Produces: `CE.saveState(fs, path, st, encode) -> ok, err`; `CE.loadState(fs, path, decode) -> st|nil, source`; `CE.defaultFs()` returning `{read, write, remove, rename}` built on `io.open`, `os.remove`, `os.rename`; `CE.validState(st)`.

- [ ] **Step 1: Write failing tests** (append; fake fs is an in-memory table; `encode`/`decode` are a simple JSON-ish serializer — since only schema numbers/strings/tables matter, implement test serialize/deserialize with a tiny deterministic encoder in the test, or store as Lua table via a "encode = identity" fake: store must treat encoded string as opaque string, so identity encode must return a string. Use a test `enc`/`dec` pair built from `loadstring`-less approach: simplest, `encode = function(t) return require_lua_serialize(t) end` — too heavy. Instead the store only calls `encode(st)` and expects a string; fake `encode = function() return 'STATE' end`, `decode = function(s) return nil, 'bad' end` or a controllable fake; for round-trip test use `encode = function(t) return t.tag or 'STATE' end`? Better: `store` tests use a fake where `enc = function(st) return st` is NOT a string. Pin instead: `CE.saveState(fs, path, st, encode)` writes `encode(st)`; tests can pass `encode = function(t) return 'S:' .. tostring(t.rev) .. ':' .. #t.offers end` and `decode = function(s) if s == valid then return expectedState end return nil end`, since store validity checks happen on decoded state. Round-trip with real JSON is covered by client/session tests via identity; for store logic, opaque string is enough.)

```lua
local function memfs()
  local files = {}
  return { files = files,
    read = function(p) return files[p] end,
    write = function(p, s) files[p] = s; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b] = files[a]; files[a] = nil; return true end,
  }
end
local st2 = CE.newState('srvX'); st2.rev = 7; st2.offers = { { boardId = '1' } }
local fs = memfs()
local enc = function(t) return 'JSON(' .. tostring(t.rev) .. ',' .. #t.offers .. ')' end
local dec = function(s)
  local rev, n = s:match('^JSON%((%d+),(%d+)%)$')
  if not rev then return nil end
  local st = CE.newState('srvX'); st.rev = tonumber(rev)
  for i = 1, tonumber(n) do st.offers[i] = { boardId = tostring(i) } end
  return st
end
assert(CE.saveState(fs, 'p/state.json', st2, enc) == true)
assert(fs.files['p/state.json'] == 'JSON(7,1)')
local loaded, src = CE.loadState(fs, 'p/state.json', dec)
assert(src == 'main' and loaded.rev == 7 and #loaded.offers == 1)
-- second save rotates old main into .bak
st2.rev = 8
assert(CE.saveState(fs, 'p/state.json', st2, enc) == true)
assert(fs.files['p/state.json'] == 'JSON(8,1)' and fs.files['p/state.json.bak'] == 'JSON(7,1)')
-- corrupt main falls back to bak
fs.files['p/state.json'] = 'garbage'
local l2, s2src = CE.loadState(fs, 'p/state.json', dec)
assert(s2src == 'bak' and l2.rev == 7)
-- both corrupt -> nil
fs.files['p/state.json.bak'] = 'garbage2'
local l3, s3src = CE.loadState(fs, 'p/state.json', dec)
assert(l3 == nil and s3src == nil)
-- invalid schema rejected
fs.files['p/state.json'] = 'JSON(9,0)'; fs.files['p/state.json.bak'] = nil
local l4 = CE.loadState(fs, 'p/state.json', function() local s = CE.newState('x'); s.schema = 99; return s end)
assert(l4 == nil)
-- write failure reports false
local badfs = memfs(); badfs.write = function() return false end
assert(CE.saveState(badfs, 'p/state.json', st2, enc) == false)
print('coop-server task4 ok')
```

Also append a validation detail: `CE.validState` requires table, `schema == 1`, `type(rev)=='number'`, `type(seq)=='number'`, `type(offers)=='table'` and `type(serverId)=='string'`.

- [ ] **Step 2: Run tests** — `npm test`; Expected: FAIL (`CE.saveState` nil).

- [ ] **Step 3: Implement**:

```lua
function CE.validState(st)
  return type(st) == 'table' and st.schema == 1 and type(st.serverId) == 'string'
    and type(st.rev) == 'number' and type(st.seq) == 'number' and type(st.offers) == 'table'
end

function CE.defaultFs()
  return {
    read = function(path)
      local f = io.open(path, 'rb'); if not f then return nil end
      local s = f:read('*a'); f:close(); return s
    end,
    write = function(path, s)
      local f = io.open(path, 'wb'); if not f then return false end
      local ok = f:write(s); f:close(); return ok ~= nil
    end,
    remove = function(path) os.remove(path) end,
    rename = function(a, b) return os.rename(a, b) ~= nil end,
  }
end

function CE.loadState(fs, path, decode)
  for _, item in ipairs({ { path, 'main' }, { path .. '.bak', 'bak' } }) do
    local raw = fs.read(item[1])
    if raw then
      local ok, st = pcall(decode, raw)
      if ok and CE.validState(st) then return st, item[2] end
    end
  end
  return nil, nil
end

function CE.saveState(fs, path, st, encode)
  local okE, text = pcall(encode, st)
  if not okE or type(text) ~= 'string' then return false, 'encode' end
  local tmp = path .. '.tmp'
  if not fs.write(tmp, text) then return false, 'write' end
  local old = fs.read(path)
  if old then fs.write(path .. '.bak', old) end
  fs.remove(path)
  if not fs.rename(tmp, path) then
    if not fs.write(path, text) then return false, 'rename' end
    fs.remove(tmp)
  end
  return true
end
```

- [ ] **Step 4: Run tests** — Expected: PASS.
- [ ] **Step 5: Commit** — `git add ... && git commit -m "feat(coop): server state persistence with backup fallback"`.

---

### Task 5: Server runtime — sessions, events, presence, sweep, BeamMP install

**Files:**
- Modify: `coop/server/CargoEarthCoop/main.lua`
- Modify: `tests/coop-server.lua`

**Interfaces:**
- Consumes: Tasks 2–4 (`CE.newState`, `publish`, `claim`, `close`, `sweep`, `summaryView`, `playerKey`, `loadState`, `saveState`, `defaultFs`, `validState`).
- Produces: `CE.newRuntime(env)`, runtime methods listed in the Contract summary, `CE.install(MP, Util, opts)`, global `CE_on*` handlers, debounced persistence on every mutation.

Runtime details to implement exactly:

- `rt:boot()`: if `rt.state` already set return true; `loadState(...)`; if nil → `CE.newState(newServerId())` (random hex from `math.random` seeded with `os.time()` + address, 8 hex chars) and persist; if loaded from `'bak'`, re-save main. Log via `env.log` on fallback or fresh start. Return boolean.
- `rt:now()` = `env.now()` (injected; default `os.time`).
- `rt:keyOf(pid)` = `CE.playerKey(mp.GetPlayerName(pid), ipOf(pid))` where `ipOf` pcalls `mp.GetPlayerIdentifiers(pid)` and reads `.ip` (string or nil). `rt:nameOf(pid)` = `mp.GetPlayerName(pid)` or `'Player'`.
- `rt:send(pid, event, payload)`: `env.mp.TriggerClientEvent(pid, event, env.util.JsonEncode(payload))` wrapped in pcall.
- `rt:onlineList()`: iterate `pairs(rt.sessions)` sorted by key (deterministic) → `{ {key=..., name=...}, ... }`.
- `rt:boardMessage()` → `{ rev = st.rev, board = CE.summaryView(st), online = rt:onlineList() }`.
- `rt:broadcastBoard()`: for each pid in `rt.sessions` send `ceCoopBoard`, boardMessage.
- `rt:persist()`: `CE.saveState(env.fs, env.statePath, st, env.util.JsonEncode)`; log error on failure (do not crash; keep serving).
- `rt:onHello(pid, data)`: decode; if not table → ignore. If `msg.proto ~= cfg.proto or msg.addon ~= cfg.addon` → send `ceCoopRefused {reason='version'}` and return (do not register session). Else compute key/name; `rt.sessions[pid] = {key=key, name=name}`; `rt.offlineSince[key] = nil`; send `ceCoopWelcome { proto=cfg.proto, serverId=st.serverId, playerKey=key, rev=st.rev, board=CE.summaryView(st), online=rt:onlineList(), config={ offerTtlSeconds=cfg.offerTtlSeconds, maxOffersPerPublisher=cfg.maxOffersPerPublisher } }`; broadcast board.
- `rt:onBoardPublish(pid, data)`: session must exist (else ignore); decode; validate `type(msg.offers)=='table'`; encoded size guard: `#env.util.JsonEncode(msg) > cfg.maxPublishBytes` → ignore (or send `ceCoopBoardError { err='too_large' }` — define event `ceCoopBoardError {err}` and client sets notice; pin this event). Call `CE.publish(st, s.key, s.name, msg.offers, now, cfg)`; on error send `ceCoopBoardError {err=err}` to pid; on success `rt:persist()` + broadcast.
- `rt:onBoardClaim(pid, data)`: session must exist; decode; boardId `msg.boardId` may be string or number → `tostring`; call `CE.claim`; on success send `ceCoopClaimResult {boardId=id, ok=true, job=job}` to pid, persist + broadcast; on error send `ceCoopClaimResult {boardId=id, ok=false, err=err}` and if err=='expired' persist+broadcast (offer removed).
- `rt:onBoardClose(pid, data)`: session must exist; decode; outcome restricted to `'delivered'|'canceled'|'failed'` (anything else → ignore); call `CE.close`; on success and state changed (compare rev before/after) persist + broadcast.
- `rt:onDisconnect(pid)`: session = sessions[pid]; if session then `sessions[pid] = nil`; `offlineSince[session.key] = now`; broadcast board. If no session (never hello'd) just remove.
- `rt:onSweep()`: `changed = CE.sweep(st, now, cfg, offlineSince)`; if changed persist + broadcast. Also prune stale offlineSince entries for keys not in sessions and not referenced by any claimed offer? optional; keep simple (tiny map).
- `CE.newRuntime(env)`: merges `CE.config` with `env.config`; requires `env.mp`, `env.util`, `env.fs or CE.defaultFs()`, `env.now or os.time`, `env.statePath or cfg.stateFile`, `env.log or print`; returns rt with methods via metatable or closures.
- `CE.install(MP, Util, opts)`: `opts = opts or {}`; cfg overrides; read optional `opts.configFile` (JSON, ignore when absent; `pcall(Util.JsonDecode, raw)` + merge known keys) ? Keep phase 1 simple: no config.json loading (document in README that config is edited in `config` table / future); `rt = CE.newRuntime({mp=MP, util=Util, fs=CE.defaultFs(), statePath = cfg.stateFile, log=print})`; `_G.CE_rt = rt`; `rt:boot()`; register:
  - `MP.RegisterEvent('ceCoopHello', 'CE_onHello')` etc. for `ceCoopBoardPublish`, `ceCoopBoardClaim`, `ceCoopBoardClose`, `onPlayerDisconnect` → `CE_onDisconnect`, `ceCoopSweep` → `CE_onSweep`.
  - `if MP.CreateEventTimer then MP.CreateEventTimer('ceCoopSweep', cfg.sweepIntervalMs) end`.
  Global wrappers route `(pid, data)` to `_G.CE_rt`.
  At file end (bottom): `if rawget(_G,'MP') and rawget(_G,'MP').RegisterEvent and rawget(_G,'Util') then CE.install(MP, Util) end`.

Tests (fake env in Lua):

```lua
local function fakeMP()
  local mp = { sent = {}, names = { [1] = 'Alice', [2] = 'Bob' }, ips = { [1] = '10.0.0.1', [2] = '10.0.0.1' } }
  function mp.GetPlayerName(pid) return mp.names[pid] end
  function mp.GetPlayerIdentifiers(pid) return { ip = mp.ips[pid] } end
  function mp.TriggerClientEvent(pid, event, data) mp.sent[#mp.sent + 1] = { pid = pid, event = event, data = data } end
  return mp
end
local memfs = ... -- reuse memfs/enc/dec style, here identity JSON: util.JsonEncode=function(t) return t end, JsonDecode=function(d) return d end works because runtime passes tables straight through
local fsm = memfs(); local now = 1000; local mp = fakeMP()
local rt = CE.newRuntime({ mp = mp, util = { JsonEncode = function(t) return t end, JsonDecode = function(d) return d end },
  fs = fsm, now = function() return now end, statePath = 'st.json', log = function() end })
assert(rt:boot() == true)
-- wrong version refused
rt:onHello(1, { proto = 1, addon = 'wrong' })
assert(mp.sent[#mp.sent].event == 'ceCoopRefused' and mp.sent[#mp.sent].data.reason == 'version')
-- hello welcome
rt:onHello(1, { proto = 1, addon = '0.15.0-coop.1' })
local w = mp.sent[#mp.sent]
assert(w.event == 'ceCoopWelcome' and w.pid == 1 and w.data.playerKey == CE.playerKey('Alice', '10.0.0.1'))
assert(w.data.online[1].name == 'Alice' and #w.data.board == 0)
rt:onHello(2, { proto = 1, addon = '0.15.0-coop.1' })
-- publish by Alice (pid 1)
mp.sent = {}
local desc = { kind = 'courier', convoyable = true, summary = { title = 'Order', pay = 100 }, job = { id = 'j1', kind = 'food' } }
rt:onBoardPublish(1, { offers = { desc } })
assert(#mp.sent >= 2) -- broadcast to both
local board = mp.sent[#mp.sent].data
assert(board.board[1].boardId == '1' and board.board[1].job == nil and board.rev == 1)
-- unknown session ignored
mp.sent = {}
rt:onBoardPublish(99, { offers = { desc } })
assert(#mp.sent == 0)
-- Bob claims
mp.sent = {}
rt:onBoardClaim(2, { boardId = '1' })
local res
for _, m in ipairs(mp.sent) do if m.event == 'ceCoopClaimResult' then res = m end end
assert(res.pid == 2 and res.data.ok == true and res.data.job.id == 'j1')
-- Alice's second claim attempt gets taken
rt:onBoardClaim(1, { boardId = '1' })
local last = mp.sent[#mp.sent]
assert(last.event == 'ceCoopClaimResult' and last.pid == 1 and last.data.ok == false and last.data.err == 'taken')
-- persist file written
assert(fsm.files['st.json'] ~= nil)
-- disconnect marks offline; sweep after TTL removes claim and broadcasts
rt:onDisconnect(2); now = 1000 + 1801
mp.sent = {}
rt:onSweep()
assert(#mp.sent >= 1 and mp.sent[#mp.sent].event == 'ceCoopBoard' and #mp.sent[#mp.sent].data.board == 0)
-- too-large publish gets ceCoopBoardError
local rt2 = CE.newRuntime({ mp = mp, util = { JsonEncode = function(t) if t.big then return string.rep('x', 70000) end return t end, JsonDecode = function(d) return d end }, fs = memfs(), now = function() return 1 end, statePath = 'x.json', log = function() end })
rt2:boot(); rt2:onHello(1, { proto = 1, addon = '0.15.0-coop.1' }); mp.sent = {}
rt2:onBoardPublish(1, { big = true, offers = {} })
assert(mp.sent[#mp.sent].event == 'ceCoopBoardError' and mp.sent[#mp.sent].data.err == 'too_large')
print('coop-server task5 ok')
```

Note on size check: runtime checks `#JsonEncode(msg) > cfg.maxPublishBytes`; with identity fake for normal messages `#table` fails, so implement check as: `local enc = env.util.JsonEncode(msg); if type(enc) == 'string' and #enc > cfg.maxPublishBytes then ... end` — identity-encoded tables are skipped and the explicit test crypto uses string result. Keep that condition in code.

- [ ] **Step 2: Run tests** — Expected: FAIL.
- [ ] **Step 3: Implement** runtime + install as specified.
- [ ] **Step 4: Run tests** — Expected: PASS. Also verify the file parses under plain `lua` semantics by loading `main.lua` with `MP = nil` in tests (already happens, since `require('main')` runs with no MP global).
- [ ] **Step 5: Commit** — `git add ... && git commit -m "feat(coop): server BeamMP wiring, sessions and presence"`.

---

### Task 6: Client pure helpers — `coop_protocol.lua`

**Files:**
- Create: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop_protocol.lua`
- Create: `tests/coop-client.lua`
- Modify: `tests/run.cjs` (add `tests/coop-client.lua` right after `tests/coop-server.lua`)

**Interfaces:**
- Consumes: nothing (pure Lua, no globals at load).
- Produces: module `P` with:
  - `P.sanitize(v)` → deep copy containing only tables with string/number keys (array part preserved) and boolean/number/string leaves; functions/userdata/threads/nil-in-arrays dropped; cycles (same table seen on current path) dropped; non-string/number keys dropped; non-finite numbers converted to strings? keep simple: keep numbers (NaN/inf are not produced by the mod).
  - `P.descriptor(mode, job)` → desc, nil | nil, 'bad_job'. `kind`: `'courier'` if mode=='courier', `'trucking'` if mode=='trucking', otherwise nil,'bad_job'. `convoyable = (kind == 'courier' or kind == 'trucking')`. Requires `type(job)=='table'`, `type(job.from)=='table' and type(job.from.g)=='table' and type(job.from.g[1])=='number'`, same for `job.to.g[1..2]`. `summary = { title = tostring(job.cargoName or job.cargo or 'Job'), cargoLabel = tostring(job.cargoName or job.cargo or ''), from = { lat = job.from.g[1], lon = job.from.g[2], name = tostring(job.from.n or '') }, to = { lat = job.to.g[1], lon = job.to.g[2], name = tostring(job.to.n or '') }, pay = tonumber(job.pay) or 0, distanceKm = tonumber(job.km) or 0, requirements = (kind == 'courier') and 'Any car' or ('Truck' .. (job.trailer and (' / ' .. tostring(job.trailer)) or '')) }`. `job = P.sanitize(job)` with `job.coop`, `job.paymentId`, `job.startedAt` removed.
  - `P.claimJob(boardId, job)` → new table or nil if job not table/from/to missing: copy = `P.sanitize(job)`; `copy.id = tostring(copy.id or 'coop') .. ':coop:' .. tostring(boardId)`; `copy.coop = { boardId = tostring(boardId) }`; `copy.paymentId = nil`; `copy.startedAt = nil`; return copy.

- [ ] **Step 1: Write failing tests** in `tests/coop-client.lua`:

```lua
local P = require('cargoEarth/coop_protocol')
local function courierJob()
  return { id = 'r1>addr1', kind = 'food', from = { id = 'r1', n = 'Bistro', g = { 50.08, 14.42 } },
    to = { id = 'addr1', n = 'Home', g = { 50.09, 14.43 } }, cargo = 'food', cargoName = 'Pizza', km = 2.4, pay = 180,
    fn = function() end, nested = { ok = true, cycle = nil } }
end
local j = courierJob(); j.nested.cycle = j
local d, err = P.descriptor('courier', j)
assert(d and err == nil and d.kind == 'courier' and d.convoyable == true)
assert(d.summary.title == 'Pizza' and d.summary.from.lat == 50.08 and d.summary.to.name == 'Home' and d.summary.pay == 180)
assert(d.summary.requirements == 'Any car' and d.job.fn == nil and d.job.nested.cycle == nil and d.job.nested.ok == true)
local truck = { id = 'd1>d2:gravel:1', from = { n = 'Quarry', g = { 50.1, 14.1 } }, to = { n = 'Site', g = { 50.2, 14.2 } },
  cargoName = 'Gravel', trailer = 'tipper', km = 40, pay = 4200, haul = { gg = true }, paymentId = 'x', startedAt = 5 }
local td = P.descriptor('trucking', truck)
assert(td.kind == 'trucking' and td.convoyable == true and td.summary.requirements:find('Truck'))
assert(td.job.paymentId == nil and td.job.startedAt == nil and td.job.haul.gg == true)
assert(P.descriptor('taxi', truck) == nil and select(2, P.descriptor('taxi', truck)) == 'bad_job')
assert(P.descriptor('courier', { from = {} }) == nil)
-- descriptor sanitization does not mutate original
assert(type(j.fn) == 'function')
-- claimJob
local cj = P.claimJob('7', truck)
assert(cj.id == 'd1>d2:gravel:1:coop:7' and cj.coop.boardId == '7' and cj.pay == 4200 and cj.paymentId == nil)
assert(cj ~= truck and cj.haul ~= truck.haul) -- deep copy
local noId = { from = { n = 'A', g = { 1, 2 } }, to = { n = 'B', g = { 3, 4 } }, pay = 1 }
assert(P.claimJob(12, noId).id == 'coop:coop:12' and P.claimJob(12, noId).coop.boardId == '12')
-- sanitize drops cycles and non-json values
local a = { 1, 2, fn = function() end }; a.self = a
local s = P.sanitize(a)
assert(s[1] == 1 and s[2] == 2 and s.fn == nil and s.self == nil)
print('coop-client task6 ok')
```

- [ ] **Step 2: Run tests** — `npm test`; Expected: FAIL (module not found).
- [ ] **Step 3: Implement `coop_protocol.lua`** with `local P = {}` and the three functions (`sanitize` uses a `seen` path set: copy then clear on return so shared non-cyclic references are preserved but cycles dropped; numeric keys only if integer? keep any number key). Return `P`.
- [ ] **Step 4: Run tests** — Expected: PASS.
- [ ] **Step 5: Commit** — `git add ... && git commit -m "feat(coop): client offer descriptor and job helpers"`.

---

### Task 7: Client session — `coop.lua` (handshake, board projection, publish, claim, close)

**Files:**
- Create: `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua`
- Modify: `tests/coop-client.lua`

**Interfaces:**
- Consumes: `coop_protocol` (Task 6), BeamNG globals `jsonEncode`, `jsonDecode`, BeamMP globals `TriggerServerEvent`, `AddEventHandler`, `RemoveEventHandler` (all read via `rawget(_G, ...)` at call time so tests can stub and single-player never fails).
- Produces: `coop` module with the Client contract in the summary above; `coop.setup(core, state, deps)` stores `core` (the `cargoEarth_core` module table, may be `nil` before core loads), `state` (the core `S` table) and `deps = { inOwnCar = fn }`.

Behaviour to implement exactly:

- Module state: `VERSION='0.15.0-coop.1'`, `PROTO=1`, `core`, `S`, `deps`, `available=false`, `welcomed=false`, `refused=false`, `wantHello=false`, `helloSentAt=nil`, `nextHelloAt=0`, `handlersAdded=false`, `serverId=nil`, `playerKey=nil`, `rev=-1`, `board={}` (array of summary offers), `online={}`, `cfg={}`, `pendingBoardId=nil`, `pendingAt=nil`, `notice=nil`, `noticeAt=nil`, `nextPublishAt=0`, `closed={}` (set of boardIds already closed), `clock=0` (own clock accumulated from `tick(dt)`), `refusedReason=nil`.
- Send helper: `local function send(event, payload)` → if `rawget(_G,'TriggerServerEvent')` and `rawget(_G,'jsonEncode')` then `pcall(TriggerServerEvent, event, jsonEncode(payload))`.
- Handlers registered once by `ensureHandlers()`: `AddEventHandler('ceCoopWelcome', onWelcome, 'cargoEarthCoop')`, `'ceCoopRefused'`, `'ceCoopBoard'`, `'ceCoopClaimResult'`, `'ceCoopBoardError'`. Handler arg `data` may be a JSON string (game) or table (tests identity); decode via `local ok, m = pcall(jsonDecode, data); if not ok or type(m) ~= 'table' then return end`.
- `onWelcome(m)`: if `m.proto ~= PROTO` then refused=true return. Set welcomed=true, refused=false, available=true; store serverId, playerKey, rev, board (m.board or {}), online (m.online or {}), cfg (m.config or {}); reconcile active jobs: for each order `o` in `S.orders` with `o.job.coop.boardId` → if no offer in board with that boardId then `o.job.coop.expired = true` else `o.job.coop.expired = nil`. Clear notice.
- `onRefused(m)`: refused=true, welcomed=false, refusedReason = m.reason or 'version'.
- `onBoard(m)`: if `type(m.rev)=='number'` and `m.rev >= rev` then store rev, board, online; else ignore stale. For pending claim? no.
- `onClaimResult(m)`: `local id = tostring(m.boardId or '')`; if id ~= tostring(pendingBoardId or '') then ignore (stale); clear pending. If `m.ok and type(m.job)=='table'` → `inject(id, m.job)`: `local job = P.claimJob(id, m.job)`; if not job → notice 'Invalid job from server.' return; if `core and core.takeJob` then `local okTake = core.takeJob(job)` (pcall); if okTake then `notice=nil` else `send('ceCoopBoardClose', {boardId=id, outcome='failed'})`; `notice='Cannot take this job here (check your vehicle).'`; end. Else (failure) map err: taken→'Job was already taken.', gone→'Job is no longer available.', expired→'Job expired.', bad_request→'Bad request.', else 'Server refused the job.' → set notice; noticeAt=clock.
- `onBoardError(m)`: if err=='too_large' then notice='Offers are too large to publish.' else notice='Server refused the offers ('..tostring(err)..').'; noticeAt=clock.
- `ensureHandlers()` called from `tick` when `rawget(_G,'AddEventHandler')` exists and not handlersAdded. If BeamMP disappears (`TriggerServerEvent` nil) → call `dropSession()`: welcomed=false, available=false, handlers Added? can't remove reliably; just leave handlers registered (they ignore when not welcomed? handlers still process welcome if server sends; fine) — set wantHello=false? When BeamMP gone, set available=false, welcomed=false, wantHello stays; next tick if available again re-hello.
- `coop.available()` → bool computed: `rawget(_G,'TriggerServerEvent') ~= nil and rawget(_G,'AddEventHandler') ~= nil`.
- `coop.tick(dt)`: `clock = clock + (dt or 0)`; `local avail = coop.available()`; if not avail then if welcomed then dropSession() end return end; `available = true`; `ensureHandlers()`; if welcomed or refused then maybe timeout pending (if pendingBoardId and clock - pendingAt > 10 → pendingBoardId=nil, notice='No answer from server.'); return end. If `wantHello` and clock >= nextHelloAt → if `helloSentAt and not nextHelloAt ...` send hello: `helloSentAt = clock; nextHelloAt = clock + 10; send('ceCoopHello', { proto=PROTO, addon=VERSION })`; on first send announce? Ensure `nextHelloAt` starts at current clock: initialize `nextHelloAt = 0` and clock starts 0 → first tick sends immediately when wantHello; after send sets `nextHelloAt = clock + 10`. Reduce spam: on join it's one hello per 10 s until welcome/refused.
  Pending claim timeout check also runs when welcomed.
- `coop.onWorldReady()`: `wantHello = true; nextHelloAt = 0;` (send on next tick). If already welcomed keep session.
- `coop.reset()`: welcomed=false; wantHello=false; board={}; online={}; rev=-1; pendingBoardId=nil; pendingAt=nil; notice=nil; refused=false; refusedReason=nil; nextHelloAt=0; helloSentAt=nil; closed={}; nextPublishAt=0; (keep handlers registered; keep available detection dynamic).
- `coop.publishOffers()`: if not welcomed or not core or not S then return; local descs={}; local mode = S.mode; if type(S.offers)=='table' then for _, j in ipairs(S.offers) do local d = P.descriptor(mode, j); if d then descs[#descs+1] = d end end end; if mode ~= 'courier' and mode ~= 'trucking' then descs = {} end; send('ceCoopBoardPublish', { offers = descs }).
- `coop.phoneTick()`: if not welcomed or not S or not core then return; if S.job then return end; if deps and deps.inOwnCar and not deps.inOwnCar() then return end; if clock < nextPublishAt then return end; nextPublishAt = clock + 20; if core.generate then pcall(core.generate) end; coop.publishOffers(). (When S.parts/S.job set etc. phoneTick in core isn't reached; additional `S.career and S.career.employment` guard is handled by core before calling.)
- `coop.take(boardId)`: if not welcomed then return false end; if pendingBoardId then return false end; pendingBoardId = tostring(boardId); pendingAt = clock; notice=nil; send('ceCoopBoardClaim', { boardId = tostring(boardId) }); return true.
- `coop.onJobEnded(job, outcome)`: if not welcomed or type(job)~='table' then return end; local c = job.coop; if type(c)~='table' or c.boardId == nil then return end; local id=tostring(c.boardId); if closed[id] then return end; closed[id]=true; local oc = outcome; if oc ~= 'delivered' and oc ~= 'canceled' and oc ~= 'failed' then oc='failed' end; send('ceCoopBoardClose', { boardId=id, outcome=oc }).
- `coop.phoneState()`: if not available then return nil end; local status = 'unavailable'; if welcomed then status='active' elseif refused then status='outdated' end; offers list: for each o in board → `{ boardId=o.boardId, kind=o.kind, convoyable=o.convoyable==true, summary=o.summary, publisher=o.publishedByName, mine=(o.publishedBy==playerKey), state=o.state, takenByName=o.claimedByName, takenByMe=(o.claimedBy==playerKey), pending=(pendingBoardId==o.boardId) }`; online names list `{ {name=..., key=...} }`; return `{ status=status, notice=notice, online=onlineList, offers=offers, pending=pendingBoardId ~= nil, serverId=serverId }`. (Notice expires after 6s: if notice and clock - (noticeAt or 0) > 6 then notice=nil.)
- `coop.active()` → `welcomed == true`.

Tests in `tests/coop-client.lua` (append; identity `jsonEncode/jsonDecode` fakes; fake `TriggerServerEvent`, `AddEventHandler`; fake core `{ generate = function() generated = generated + 1 end, takeJob = function(j) taken[#taken+1]=j; return takeOk end }`; fake S `{ mode='courier', job=nil, orders={}, offers={ { id='a', cargoName='Pie', from={n='R',g={50,14}}, to={n='C',g={50.1,14.1}}, km=1, pay=90 } } }`):

```lua
-- after Task 6 tests
local sent = {}
local handlers = {}
_G.TriggerServerEvent = function(name, data) sent[#sent+1] = { name = name, data = data } end
_G.AddEventHandler = function(name, fn, tag) handlers[name] = fn end
_G.RemoveEventHandler = function() end
_G.jsonEncode = function(t) return t end
_G.jsonDecode = function(t) return t end
-- require coop fresh (note: the module caches state per require; use one require for this chunk)
local coop = require('cargoEarth/coop')
local generated, taken, takeOk = 0, {}, true
local fakeCore = { generate = function() generated = generated + 1 end,
  takeJob = function(j) taken[#taken+1] = j; return takeOk end }
local fakeS = { mode = 'courier', job = nil, orders = { { job = {} } },
  offers = { { id = 'a', cargoName = 'Pie', from = { n = 'R', g = { 50, 14 } }, to = { n = 'C', g = { 50.1, 14.1 } }, km = 1, pay = 90 } } }
coop.setup(fakeCore, fakeS, { inOwnCar = function() return true end })
assert(coop.active() == false and coop.phoneState() == nil) -- available() false until tick sees globals
coop.tick(1); assert(coop.phoneState() ~= nil and coop.phoneState().status == 'unavailable') -- wantHello false -> no hello
assert(#sent == 0)
coop.onWorldReady(); coop.tick(1)
assert(#sent == 1 and sent[1].name == 'ceCoopHello' and sent[1].data.proto == 1 and sent[1].data.addon == '0.15.0-coop.1')
coop.tick(2); assert(#sent == 1) -- not before 10 s
-- welcome
handlers['ceCoopWelcome']({ proto = 1, serverId = 's1', playerKey = 'kA', rev = 3, board = {}, online = { { key='kA', name='Alice' } }, config = {} })
assert(coop.active() == true and coop.phoneState().status == 'active')
-- publish
coop.phoneTick()
assert(generated == 1 and sent[#sent].name == 'ceCoopBoardPublish' and sent[#sent].data.offers[1].kind == 'courier')
assert(sent[#sent].data.offers[1].job.fn == nil and sent[#sent].data.offers[1].job.coop == nil)
assert(fakeS.orders[1].job.coop == nil) -- personal state untouched
sent = {}
-- board update from server
handlers['ceCoopBoard']({ rev = 4, board = { { boardId='9', kind='courier', convoyable=true, publishedBy='kB', publishedByName='Bob', state='open', summary={ title='Parcel', pay=120 } } }, online = { { key='kB', name='Bob' } } })
local ps = coop.phoneState()
assert(#ps.offers == 1 and ps.offers[1].boardId == '9' and ps.offers[1].publisher == 'Bob' and ps.offers[1].mine == false)
-- stale board ignored
handlers['ceCoopBoard']({ rev = 2, board = {}, online = {} })
assert(#coop.phoneState().offers == 1)
-- claim success injects job
assert(coop.take('9') == true)
assert(sent[#sent].name == 'ceCoopBoardClaim' and sent[#sent].data.boardId == '9')
assert(coop.take('9') == false) -- one pending at a time
handlers['ceCoopClaimResult']({ boardId='9', ok=true, job={ id='j', kind='food', from={n='R',g={50,14}}, to={n='C',g={50.1,14.1}}, km=1, pay=120 } })
assert(#taken == 1 and taken[1].id == 'j:coop:9' and taken[1].coop.boardId == '9' and taken[1].pay == 120)
-- claim rejected shows notice
handlers['ceCoopBoard']({ rev = 5, board = { { boardId='10', kind='courier', concern=nil, publishedBy='kB', publishedByName='Bob', state='open', summary={} } }, online = {} })
coop.take('10')
handlers['ceCoopClaimResult']({ boardId='10', ok=false, err='taken' })
assert(coop.phoneState().notice:find('already taken'))
assert(#taken == 1)
-- failed injection closes the offer
takeOk = false
handlers['ceCoopBoard']({ rev = 6, board = { { boardId='11', kind='courier', publishedBy='kB', publishedByName='Bob', state='open', summary={} } }, online = {} })
coop.take('11'); sent = {}
handlers['ceCoopClaimResult']({ boardId='11', ok=true, job={ id='j2', from={n='R',g={50,14}}, to={n='C',g={50.1,14.1}} } })
assert(sent[#sent].name == 'ceCoopBoardClose' and sent[#sent].data.outcome == 'failed')
takeOk = true
-- close once on job end
local job = { id='x', coop = { boardId='9' } }
sent = {}
coop.onJobEnded(job, 'delivered'); coop.onJobEnded(job, 'delivered')
assert(#sent == 1 and sent[1].name == 'ceCoopBoardClose' and sent[1].data.outcome == 'delivered')
sent = {}
coop.onJobEnded({ id='plain' }, 'delivered'); assert(#sent == 0)
-- refusal
coop.reset(); sent = {}
handlers['ceCoopRefused']({ reason='version' })
assert(coop.active() == false and coop.phoneState().status == 'outdated')
-- no hello loop after refusal
coop.onWorldReady(); coop.tick(50); assert(#sent == 0)
-- welcome reconciles expired job
coop.reset()
fakeS.orders = { { job = { id='old', coop = { boardId='5' } } } }
handlers['ceCoopWelcome']({ proto=1, serverId='s1', playerKey='kA', rev=7, board={}, online={}, config={} })
assert(fakeS.orders[1].job.coop.expired == true)
assert(fakeS.orders[1].job.pay == nil) -- untouched career
-- strict no-op without BeamMP
_G.TriggerServerEvent = nil; _G.AddEventHandler = nil
coop.reset(); coop.tick(1)
assert(coop.active() == false and coop.phoneState() == nil)
print('coop-client task7 ok')
```

Note: the existing Task 6 tests at the top of the file need `coop` reloaded cleanly; keep all tests in one Lua chunk and only `require('cargoEarth/coop')` once.

- [ ] **Step 2: Run tests** — Expected: FAIL (module not found).
- [ ] **Step 3: Implement `coop.lua`** as specified, then return module.
- [ ] **Step 4: Run tests** — Expected: PASS + full `npm test` green.
- [ ] **Step 5: Commit** — `git commit -am "feat(coop): client session handshake, board and claim injection"` (add new files).

---

### Task 8: Core hooks — setup, tick, world-ready, unload, `M.takeJob`

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua`
- Modify: `mod/cargo_earth/ui/modinfo.json`? Only if the mod has a version there; set `M.VERSION = '0.15.0-coop.1'` in `core.lua` (required). (Skip package.json bump.)
- Modify: `tests/coop-client.lua` (add core-integration assertions using the real core, if the existing harness already loads core in tests; otherwise assert via constants and a syntax check only).

**Interfaces:**
- Consumes: `coop` module (Task 7): `setup`, `tick`, `onWorldReady`, `reset`, `active`, `phoneTick`, `take`, `publishOffers`, `onJobEnded`, `phoneState`.
- Produces: `M.VERSION = '0.15.0-coop.1'`; `M.takeJob(job) -> boolean` (true if the job was added to `S.orders`); `coop.setup(M, S, { inOwnCar = function() return garage.inOwnCar(M.G, S.career.garage) end })` called once at module load (after all functions/S exist, just before `return M`); hooks in `onUpdate`, `onBeamNGEarthWorldReady`, `onExtensionUnloaded`; co-op branch in `phoneTick` after the first guard line; close hooks in `finishDelivery`, `M.cancel`, `M.spoil`.

- [ ] **Step 1: Write failing test** (in `tests/coop-client.lua`, appended):

```lua
-- Task 8: real core wires coop without BeamMP
_G.TriggerServerEvent = nil; _G.AddEventHandler = nil
local core = require('cargoEarth/core')
assert(core.VERSION == '0.15.0-coop.1')
assert(type(core.takeJob) == 'function')
-- single-player no-op: tick processes fine with no BeamMP globals
pcall(core.onUpdate, 0.016, 0.016)
print('coop-client task8 ok')
```

(If the existing `tests/run.cjs`/`tests/career.lua` already requires core in an environment where calling `onUpdate` needs game globals, wrap the tick assertion in `pcall` and additionally check `core.onExtensionLoaded`/lifecycle hooks remain callable as the existing tests expect.)

- [ ] **Step 2: Run tests** — Expected: FAIL (`core.VERSION` still `0.14.0`, `core.takeJob` nil).

- [ ] **Step 3: Implement core edits**

1. `M.VERSION = '0.15.0-coop.1'` at the top.
2. After the module requires block add: `local coop = require('cargoEarth/coop')`.
3. Right before `return M` at the end: `coop.setup(M, S, { inOwnCar = function() return garage.inOwnCar(M.G, S.career.garage) end })`.
4. `M.onUpdate(dtReal, dtSim)`: as the first or second line add `coop.tick(dtReal)`.
5. `M.onBeamNGEarthWorldReady()`: after `if not M.chosen() then return end` add `coop.onWorldReady()`.
6. `M.onExtensionUnloaded()`: add `coop.reset()` before the final `end`.
7. Export `M.takeJob` near `M.take(i)`:

```lua
-- co-op: take a job supplied by the shared board (returns true when it was added to S.orders)
function M.takeJob(j)
  local n = #S.orders
  takeJob(j)
  return #S.orders > n
end
```

8. In `phoneTick()` right after the first guard line (`if not ph.online or S.parts or S.career.employment or S.trailerOffersWait then return end`) add:

```lua
  if coop.active() then coop.phoneTick() return end
```

- [ ] **Step 4: Run full tests** — `npm test`; Expected: PASS (existing suite + coop-client task8 output).
- [ ] **Step 5: Commit** — `git commit -am "feat(coop): wire co-op module into core lifecycle and take path"`.

---

### Task 9: Core job-end hooks — board close on deliver / cancel / fail

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua`
- Modify: `tests/coop-client.lua`

**Interfaces:**
- Consumes: `coop.onJobEnded(job, outcome)` (Task 7); `S.orders` entries `{job=..., phase=...}`.
- Produces: for every job carrying `job.coop.boardId` that leaves the active job state, exactly one `ceCoopBoardClose` with outcome `'delivered'|'canceled'|'failed'`.

- [ ] **Step 1: Write failing test** — add a small core-level test harness only if existing tests can drive the settlement quickly; otherwise test the hook wiring by stubbing `coop`? `coop` inside core is a local upvalue, not stubbable — so test via the real flow using the existing `tests/career.lua` infrastructure is heavy. Pin a minimal unit test in `tests/coop-client.lua` that only checks the source contains the calls? Prefer a behavioural test: create a co-op job through `core.takeJob` with fake globals is too deep for fengari. Keep this task's test as: after implementing, run full suite and add a focused Lua test that `coop.onJobEnded` maps outcomes (already covered Task 7). To keep TDD honest, implement the core hooks with explicit code review in Step 3 and verify via `npm test` + grep check:

```lua
-- tests/coop-client.lua Task 9
local src = io.open('mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua', 'rb'):read('*a')
assert(src:find("coop.onJobEnded(j, 'delivered')", 1, true), 'finishDelivery hook missing')
assert(src:find("coop.onJobEnded(j, 'canceled')", 1, true), 'cancel hook missing')
assert(src:find("coop.onJobEnded(j, 'failed')", 1, true), 'spoil hook missing')
print('coop-client task9 ok')
```

(Fengari has `io.open`? If not, use Node-side check in `tests/run.cjs` instead: after running Lua tests, read `core.lua` with `fs.readFileSync` and assert the three substrings. Put it there.)

- [ ] **Step 2: Run tests** — Expected: FAIL (substrings missing).

- [ ] **Step 3: Implement hooks** (read each function first; use the loop variable that holds the job object):

1. `finishDelivery(force)`: after the delivery is successfully settled and `dropOrder(j)` is called for the delivered order, add `if coop.active() then coop.onJobEnded(j, 'delivered') end` (same `j` variable as `dropOrder(j)`).
2. `M.cancel(free, all)`: for each canceled order after `dropOrder(j)` (or `dropOrder` argument) add `if coop.active() then coop.onJobEnded(j, 'canceled') end`.
3. `M.spoil(peak, ruined)`: for each ruined/failed order when it is removed from `S.orders`, add `if coop.active() then coop.onJobEnded(j, 'failed') end`.
No other job-removal paths exist for courier/trucking in phase 1; if one is found while editing (search `dropOrder(` usages), cover it with the same one-liner and note it in the commit message.

- [ ] **Step 4: Run tests** — `npm test`; Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "feat(coop): close board entries when co-op jobs finish, cancel or fail"`.

---

### Task 10: Phone state, action and UI

**Files:**
- Modify: `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (`M.phoneState`, `M.phoneAction`)
- Modify: `mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`
- Modify: `tests/phone.cjs`
- Modify: `tests/coop-client.lua` (phoneState action test with fake core is not possible for core's phoneState; test via source check in run.cjs + phone.cjs for JS)

**Interfaces:**
- Consumes: `coop.phoneState()` (returns nil or `{status, notice, online, offers, pending, serverId}`), `coop.take(boardId)`, `coop.publishOffers()`.
- Produces: `phoneState().coop`; `phoneAction('coopTake', boardId)`; `phoneAction('coopRefresh')`; phone UI co-op block in the orders/work tab.

- [ ] **Step 1: Write failing tests**

In `tests/phone.cjs` (read how existing tests load `app.js` and assert template/state behaviour; follow the same pattern), add a test that:
- the rendered/compiled phone app accepts a state with `coop: { status: 'active', online: [{name:'Alice'},{name:'Bob'}], offers: [{boardId:'9', publisher:'Bob', summary:{title:'Parcel', from:{name:'R'}, to:{name:'C'}, pay:120, requirements:'Any car'}, state:'open', pending:false}] }` and shows the offer title, publisher and a Take action calling `coopTake` with the board id;
- shows the unavailable status text when `coop.status` is `'unavailable'` or `'outdated'`;
- shows nothing when `coop` is absent (single-player unchanged).

Exact assertions depend on the existing phone.cjs helpers (it already inspects template strings and calls `phoneState`/action helpers); mirror an existing test such as the orders-tab test.

In `tests/run.cjs` add source assertions (after the Lua runs):

```js
const coreSrc = fs.readFileSync(path.join(base, 'mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua'), 'utf8')
assert(coreSrc.includes('out.coop = coop.phoneState()'), 'phoneState must expose coop state')
assert(coreSrc.includes("a == 'coopTake'"), 'phoneAction must handle coopTake')
```

- [ ] **Step 2: Run tests** — Expected: FAIL.

- [ ] **Step 3: Implement**

Core `phoneState()` (line ~3382): just before returning `out`, add:

```lua
  if coop and coop.phoneState then out.coop = coop.phoneState() end
```

Core `phoneAction(a, orderId)` (line ~3604): at the top of the dispatcher (before the existing branches), add:

```lua
  if a == 'coopTake' then if coop then coop.take(tostring(orderId or '')) end return M.phoneState() end
  if a == 'coopRefresh' then if coop then coop.publishOffers() end return M.phoneState() end
```

(If `phoneAction` returns nothing in other branches, still `return M.phoneState()` here is valid because the JS app ignores or uses the result like other actions; check how other actions return and mirror.)

Phone UI (`app.js`): in the orders/work tab template where the offers list is rendered (find the template that renders the phone's job list / `tab === 'orders'`; read the surrounding 100 lines and the JS state mapping before editing), add a block guarded by `ng-if="s.coop"`:
- Status line: `active` → "Co-op: shared board" + list of online names; `unavailable` → "Co-op server unavailable — replies only from the shared board when connected."; `outdated` → "Mod version not supported by this server — update Cargo Earth Co-op."
- Notice (if `s.coop.notice`): single line.
- Shared offers list: for each `o in s.coop.offers`: title (`o.summary.title`), publisher ("by {{o.publisher}}"), route `o.summary.from.name → o.summary.to.name`, pay `o.summary.pay`, requirements `o.summary.requirements`; if `o.state === 'open'` and not `o.pending` and not `s.coop.pending` → button `ng-click="act('coopTake', o.boardId)"` labelled "Take"; if `o.state === 'claimed'` show "Taken by {{o.takenByName}}" (or "Taken by you" when `o.takenByMe`); if `o.pending` show "Taking…".
- Keep existing stock screens untouched when `s.coop` is absent; place the co-op card at the top of the orders tab so it is visible in co-op even when the stock screen would say "waiting".
- Match the file's existing template syntax (AngularJS-style directives, `act(...)` helper, CSS classes used by the phone); add only minimal inline styles/classes if needed.

- [ ] **Step 4: Run tests** — `npm test`; Expected: PASS (all Lua + phone tests).
- [ ] **Step 5: Commit** — `git commit -am "feat(coop): phone co-op board state, actions and UI"`.

---

### Task 11: README + full verification

**Files:**
- Create: `coop/README.md`

**Interfaces:**
- Consumes: everything above.
- Produces: documentation only.

- [ ] **Step 1: Write `coop/README.md`** covering, concisely:
  - What co-op mode is (shared dispatch board for courier/trucking offers; personal careers), what it is not (no shared money/garage/convoys yet — convoys are phase 2).
  - Host setup for phase 1 testing: copy `coop/server/CargoEarthCoop/main.lua` to `<BeamMP server>/Resources/Server/CargoEarthCoop/main.lua`, create `<...>/Resources/Server/CargoEarthCoop/data/` directory, run the BeamMP server alongside the BeamNG.Earth server package; state file path is relative to the server working directory (`Resources/Server/CargoEarthCoop/data/state.json`, `.bak`, `.tmp`); reset = stop server and delete those files.
  - Player setup: BeamMP + BeamNG.Earth, stock helper installed by `CargoEarthSetup`, patched client mod (manual file replacement for phase 1; server-side `Resources/Client` zip delivery comes in phase 4), never both original and patched mods at once.
  - Protocol summary table (events and payloads from the Contract summary) and config keys + defaults.
  - How to run tests (`npm install`, `npm test`) and what the co-op tests cover.
  - Known phase-1 limitations and next steps (phase 2 convoys, phase 3 taxi/bus/coach/tow adapters, phase 4 bundle + two-client acceptance; host must verify BeamMP server working directory and event payload limits in-game).
- [ ] **Step 2: Full verification run**

```powershell
npm test
git status --short   # only intended files changed/untracked
```

Expected: all tests pass. Record in README doubts that still need in-game validation (BeamMP event payload size, server working directory for `stateFile`, client `jsonEncode`/`jsonDecode` availability on BeamMP/Earth setup).

- [ ] **Step 3: Commit** — `git add coop/README.md && git commit -m "docs(coop): phase 1 install, protocol and test notes"`.

---

## Self-Review Notes

- Spec coverage for phase 1: shared board server (Tasks 2–5), presence (Task 5), courier/trucking descriptors + injection + close (Tasks 6–9), phone state/actions/UI (Task 10), fallback/no-op checks (Tasks 7, 8), install notes (Task 11). Deferred by design to later phases: convoys (§7), taxi/bus/coach/tow adapters, phase-2 shared `job.coop.convoyId`, packaging/build script (phase 4).
- Review Focus tests live in: Task 6 (`sanitize` drops functions/cycles), Task 7 (co-op no-op without BeamMP, refused status/no retry loop, stale board ignored, expired local job reconcile), Task 3/5 (claim races, idempotent close, TTL/offline sweep), Task 4 (`.bak` fallback, corrupt → nil), Task 5 (publish too_large), Task 7 (job inject error closes offer and never touches personal state).
- The client `coop.lua` is loaded by `require('cargoEarth/coop')` from core at module load; `core.lua` calls `coop.setup` before `return M`, so tests that require core get a no-op co-op module when BeamMP globals are absent.
- Keep `coop_protocol.lua` top-level in `cargoEarth/` so the existing compile loop in `tests/run.cjs` picks it up automatically; only `tests/run.cjs` needs the two new Lua test files added.
