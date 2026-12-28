# Cargo Earth Co-op Phase 5 - Release Pipeline and Host Auto-Updater

**Goal:** Publishing a new co-op version is a git tag; the host server updates itself from GitHub Releases (or a custom feed) without receiving files by hand; players get the client mod from the server's `Resources/Client`.

**Delivered:**
- `coop/host-updater.py` (Python 3.9+, stdlib): `X.Y.Z-coop.N` version comparison, GitHub Releases / `feed_url`, SHA-256 verification, safe bundle validation, backup + atomic replace of `Resources/Server/CargoEarthCoop/main.lua` and `Resources/Client/cargo_earth_coop_*.zip`, old co-op client zips removed, `data/state.json` and other mods/plugins untouched, optional `restart_command`, `--check/--once/--loop/--force/--no-restart`.
- `coop/host-updater.example.json`, `coop/UPDATES.md` (release steps, updater setup, Windows scheduled task, rollback).
- `.github/workflows/coop-release.yml`: on `v*` tag runs `npm test` + updater tests, `npm run build`, publishes bundle zip + SHA-256 to a GitHub Release.
- `tests/test_coop_updater.py` run from `tests/run.cjs` when Python is available.
- Bundle (`coop/build.cjs`) ships updater, example config and UPDATES.md; `tests/coop-build.cjs` checks them.

**Not changed:** mod/plugin version `0.15.0-coop.1`, protocol 1, server/client code.
