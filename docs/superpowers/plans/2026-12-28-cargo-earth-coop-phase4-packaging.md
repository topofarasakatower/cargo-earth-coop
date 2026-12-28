# Cargo Earth Co-op Phase 4 - Packaging and Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One command builds the patched client mod zip and the `cargo-earth-coop` host bundle (server plugin, client zip, README, licence), with a two-client acceptance checklist.

**Architecture:** `coop/build.cjs` is a dependency-free Node script (also `npm run build`): it reads the version from `package.json`, verifies it matches the mod and server addon version strings, zips `mod/cargo_earth` into `Resources/Client/cargo_earth_coop_<ver>.zip`, and assembles `dist/cargo-earth-coop-<ver>/` + `.zip` with `Resources/Server/CargoEarthCoop/main.lua`, the client zip, README, ACCEPTANCE and LICENSE. Tests in `tests/coop-build.cjs` build into a temp directory and verify the archives and version refusal.

**Tech Stack:** Node (zlib) for the build and tests; Lua/fengari `npm test` unchanged.

**Spec:** `docs/superpowers/specs/2026-12-26-cargo-earth-coop-design.md` sections 11, 12 phase 4, 13, 14.

## Global Constraints

- Version stays `0.15.0-coop.1`, protocol `1`; server plugin and client protocol are not changed.
- Build script has no npm dependencies beyond Node built-ins and works on Windows/macOS/Linux.
- Build output goes under `dist/` (git-ignored); commit source, tests and docs only.
- Never publish an original `cargo_earth` zip alongside the patched client zip; the bundle ships only the patched `cargo_earth_coop_<ver>.zip` and the README states to remove/disable the original.
- MIT licence is preserved and the fork is clearly marked as modified Cargo Earth.
- `core.lua` is at Lua's 199 top-level local limit: never add a top-level local there (this phase does not touch it).
- Tests: `npm test` (~100 s) green before each commit; fast build test `node tests/coop-build.cjs`.

## Review Focus

- A host who extracts the bundle into the BeamMP server directory and restarts gets the plugin loaded and clients offered the patched zip; no original mod zip is shipped in the bundle.
- The built client zip has the mod files at its root (`lua/ge/extensions/cargoEarth/core.lua`, `scripts/cargo_earth/modScript.lua`, `ui/modules/apps/CargoEarthPhone/app.json`) and no directory-only or absolute/backslash paths.
- Version drift (package.json vs core.lua vs coop.lua vs server addon) makes the build fail loudly instead of producing an unusable bundle.
- Running `node coop/build.cjs` twice produces the same entries and does not delete other files in `dist/`.

---

### Task 1: Build script and tests

**Files:**
- Create: `coop/build.cjs`
- Create: `tests/coop-build.cjs`
- Modify: `tests/run.cjs` (run the build test), `package.json` (`build` script)

**Interfaces:**
- `coop/build.cjs` exports `VERSION_ERROR`, `versions(root)`, `checkVersions(root)`, `listFiles(dir, base)`, `createZip(entries)` (entries `{name, data}` -> Buffer, deflate, forward slashes), `readZip(buffer)` (Buffer -> `{name: Buffer}`), `buildClientZip(root, outFile)`, `buildBundle(root, outDir)` (returns `{version, dir, zip, clientZip, files}`), and runs `buildBundle(root, path.join(root,'dist','cargo-earth-coop-'+ver))` + zip when executed directly.

- [ ] **Step 1: Write failing tests in `tests/coop-build.cjs`**

Assert: `checkVersions` throws when a version differs (test with a temp copy or injected strings); `createZip` + `readZip` round-trips text and binary data and uses forward slashes with no absolute paths; building into a temp dir produces `Resources/Client/cargo_earth_coop_0.15.0-coop.1.zip` whose entries include `lua/ge/extensions/cargoEarth/core.lua`, `lua/ge/extensions/cargoEarth/coop.lua`, `lua/ge/extensions/cargoEarth/coop_protocol.lua`, `scripts/cargo_earth/modScript.lua`, `ui/modules/apps/CargoEarthPhone/app.json`, no entry named `cargo_earth.zip`/original stock zip, and no backslash; bundle folder contains `Resources/Server/CargoEarthCoop/main.lua`, `README.md`, `ACCEPTANCE.md`, `LICENSE`; bundle zip round-trips those paths.

- [ ] **Step 2: Run `node tests/coop-build.cjs` -> fails (module missing)**

- [ ] **Step 3: Implement `coop/build.cjs`** with CRC32 + deflateRawSync zip writer, zip reader for tests, version check reading `package.json`, `core.lua` (`M.VERSION = '...'`), `coop.lua` (`coop.VERSION = '...'`), server `main.lua` (`addon='...'`), recursive file listing sorted, bundle assembly including `coop/README.md` as `README.md`, `coop/ACCEPTANCE.md`, root `LICENSE`; `--out <dir>` CLI option; skip/replace without deleting unrelated files.

- [ ] **Step 4: Run `node tests/coop-build.cjs` -> passes; add `run(fs.readFileSync('tests/coop-build.cjs'...))`? tests/run.cjs runs Lua sources, so instead add a Node child check: `if (!fs.existsSync(...))` or `require('./coop-build.cjs')` directly from `tests/run.cjs` (guard `require.main === module` in the test). Add `"build": "node coop/build.cjs"` to package.json.**

- [ ] **Step 5: Commit** `feat(coop): build script for client zip and server bundle`.

### Task 2: Acceptance checklist and README packaging notes

**Files:**
- Create: `coop/ACCEPTANCE.md`
- Modify: `coop/README.md`

Write a short host + two-client acceptance checklist: extract bundle into BeamMP server dir, run server with Earth package, check `Resources/Server/CargoEarthCoop/main.lua` loaded, empty `data/` dir, state file location, reset; client setup (BeamMP + Earth + helper via CargoEarthSetup, server-delivered client zip or manual: remove original `cargo_earth`, install patched zip, never both); tests: board publish/take across two clients for courier, trucking, tow, taxi (solo), convoy join/deliver, cancel, disconnect/rejoin, server restart persistence, stock server fallback, version refusal notice, payload size notice; record results. Update README "Install" section to point to `npm run build`, bundle layout, server `Resources/Client` auto-delivery note and `coop/ACCEPTANCE.md`.

- Commit `docs(coop): phase 4 packaging notes and acceptance checklist`.

### Task 3: Full verification, bundle build, install

Run `npm test` -> exit 0; `npm run build` -> writes `dist/cargo-earth-coop-0.15.0-coop.1/` and `.zip`; rebuild `dist/cargo_earth_career_0.15.0-coop.1.zip`/client zip used for the user's BeamNG install and install the new client zip to the user's mods dir. Record results in ledger. Commit any fixes.
