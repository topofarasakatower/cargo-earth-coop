# Cargo Earth Co-op

**A co-op fork of [Cargo Earth](https://github.com/themazzy/cargo-earth) for BeamNG.drive + BeamNG.Earth + BeamMP.**

Cargo Earth turns the real world in BeamNG.Earth into a delivery career: you drive real streets, pick up food, freight, tow jobs or passengers, earn money, repair and trade cars, and grow your own little firm. **Cargo Earth Co-op** keeps every player's career personal, then puts a shared dispatch board in the middle of the server so friends can work alongside each other — taking each other's jobs and running convoys to the same destination, each in their own vehicle and each paid into their own wallet.

![Cargo Earth Co-op overview](docs/coop/screenshots/overview.png)

## What this fork adds

Everything below is the co-op layer; the career, economy, jobs, physics and world logic are the original Cargo Earth.

- **Your save stays yours.** Wallet, cars, garage, home, licences, taxes, debts, reputation and progress are saved locally in your BeamNG profile. Nothing about your personal career is stored on the server.
- **Shared dispatch board.** While you are online, free (no active job) and in one of your own cars, your current offers are published to the server board. Other players see them on their phone → **Work** → **Co-op shared board** and can press **Take**. The job becomes their own copy, checked against their vehicle and career; they drive and deliver it and are paid into their own wallet.
- **Convoys, ETS2-style.** Claiming a convoyable job opens a convoy for it. Other players press **Join** and each gets their own copy of the same delivery — same destination, own car, own payout, own payment id. The phone shows the convoy members and their statuses (joined, offline, delivered, canceled), the server can announce starts/joins/ends in chat, and the convoy closes when everyone finishes or when its time runs out.
- **All shared job kinds.** Courier, trucking/freight (including special and heavy hauls), tow and taxi offers go on the board. Taxi rides are **solo** (not joinable); tow offers are convoyable and every claimer gets the borrowed-trailer legs worked out for their own trailer and position. Bus/coach shifts and company-shift jobs stay personal — they depend on helper line data and swapping into a depot loaner vehicle.
- **Honest failure.** If a claimed job cannot be taken (your car is wrong, taxi has too few seats, trailer missing and no borrow), the local take path refuses it cleanly, you stay in your current work mode with your offers, and the board entry is closed as failed. If a job finishes while you were disconnected, rejoining reconciles the membership automatically.
- **Stock single-player.** Without BeamMP, or on a BeamMP server without the co-op plugin, the patched mod works exactly like stock Cargo Earth. Never keep the original `cargo_earth` mod and this patched mod enabled together.
- **Hands-off updates.** A push of a version tag makes GitHub Actions build and publish the host bundle; the host server can run a small Python auto-updater that downloads and applies new releases, and players receive the updated client mod from the server's `Resources/Client`.

## Screenshots

These are renders of the actual phone UI (`mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`) with sample co-op data — no game window needed to check the layout.

| Shared board and convoys | Taxi rides on the board | Active job (stock flow) |
|---|---|---|
| ![Shared board](docs/coop/screenshots/phone-board.png) | ![Taxi board](docs/coop/screenshots/phone-taxi.png) | ![Active job](docs/coop/screenshots/phone-active.png) |

On the Work tab you get the **Co-op shared board** card (online players, open offers, **Take**, **Refresh offers**, notices such as "Job was already taken" or "Co-op server unavailable") and the **Convoys** list with **Join** buttons. The right screen is the normal stock delivery screen — co-op jobs run through the same pickup, delivery, timer and payout flow.

## Install (players and host)

> **Download ONE file from [Releases](https://github.com/topofarasakatower/cargo-earth-coop/releases/latest): `CargoEarthCoop-<version>.zip`.** It contains everything — the server plugin, the patched client mod, the host auto-updater and the docs. Ignore GitHub's auto-generated "Source code" links and do not download separate checksum files: SHA-256 is shown next to the asset by GitHub and checked automatically by the updater. Do not use the stock Cargo Earth release downloads for the co-op mod — those are the original single-player mod and installer by themazzy.

### Host (BeamMP server owner)

1. Download the latest `CargoEarthCoop-<version>.zip` from [Releases](https://github.com/topofarasakatower/cargo-earth-coop/releases/latest).
2. Extract it into your BeamMP server directory (where `BeamMP-Server.exe` lives). It places:
   - `Resources/Server/CargoEarthCoop/main.lua` — the co-op server plugin (one file),
   - `Resources/Server/CargoEarthCoop/data/` — board state directory,
   - `Resources/Client/cargo_earth_coop_<version>.zip` — the patched client mod for players.
3. Make sure the BeamNG.Earth server package is already running on the same server, then start/restart BeamMP.
4. Check the server log for `CargoEarthCoop` loading and no Lua errors. The board is saved to
   `Resources/Server/CargoEarthCoop/data/state.json` (relative to the server working directory; `.bak` and `.tmp` sit beside it).
   To reset the board: stop the server and delete those files.
5. Optional: run `host-updater.py` on the host so new GitHub releases are applied automatically. See [coop/UPDATES.md](coop/UPDATES.md) and `host-updater.example.json` in the latest bundle.

### Players

Each player needs: **BeamNG.drive**, **BeamMP**, **BeamNG.Earth** (matching the server), the **Cargo Earth helper** (installed with the stock `CargoEarthSetup`, or the helper bundled with the mod), and the **patched client mod** `cargo_earth_coop_<version>.zip`.

- The server serves the client zip from `Resources/Client` through BeamMP when you join; if that does not happen, install `Resources/Client/cargo_earth_coop_<version>.zip` from the host bundle into your BeamNG `mods` folder manually.
- **Remove or disable the original `cargo_earth` mod** before enabling the patched one. Never run both.
- In game: connect, pick/resume your career, sit in your own car with no active job. The Work tab shows the co-op board and convoys when the server plugin is running; otherwise it shows "Co-op server unavailable" and you play stock.

Lithuanian step-by-step instructions: [coop/INSTALIAVIMAS-LT.md](coop/INSTALIAVIMAS-LT.md). Detailed two-client test checklist: [coop/ACCEPTANCE.md](coop/ACCEPTANCE.md). Technical reference (protocol, config, server state, tests): [coop/README.md](coop/README.md).

## How it works (short version)

```
Player A (patched Cargo Earth, own local career)          Player B (same)
   │  face / publish offers, claim, join convoy, report result
   ▼
BeamMP events with JSON payloads
   ▼
CargoEarthCoop server plugin: board, claims, convoys, presence, TTL sweep, state.json
```

- Only metadata needed to describe and claim a job travels over the network (`coop_protocol.lua` strips payment ids and runtime state; the server removes the full job from broadcasts). Personal careers stay local.
- Claiming is atomic on the server (one winner); a canceled job returns to the board with a fresh TTL; delivered/failed jobs leave it. Convoy membership is tracked per player key and reconciled on rejoin.
- Protocol version is `1`; mod version is `0.15.0-coop.2`. A client with a different addon version is refused by the server with a phone notice.
- Server state is atomic written (`state.json` + `.bak` fallback) and survives restarts. See [coop/README.md](coop/README.md) for the full event and config tables.

## Releases and updates

- Build locally: `npm install`, `npm run build` → `dist/CargoEarthCoop-<version>/` and `dist/CargoEarthCoop-<version>.zip` (client zip + server bundle, version consistency checked).
- Publish: bump the version in `package.json` / `core.lua` / `coop.lua` / server `addon`, commit, tag `v0.15.0-coop.N`, push tags. The `.github/workflows/coop-release.yml` workflow runs the tests, builds the single `CargoEarthCoop-<version>.zip` bundle and publishes a GitHub Release with the English install instructions.
- Host auto-update: `host-updater.py --config updater.json --once` (or every 15 min via a scheduled task) checks the latest release for `topofarasakatower/cargo-earth-coop`, verifies the bundle, backs up the old plugin/client zip, applies the new ones and leaves `data/state.json` and other mods untouched.
- Players get the new client zip from the server's `Resources/Client` on join (or manually from the release).

Details: [coop/UPDATES.md](coop/UPDATES.md).

## Tests

```bash
npm install
npm test        # Lua through fengari (career, phone, co-op server/client/convoy/adapters/loopback, build) + Python updater tests
python -m unittest tests.test_coop_updater
```

Covered: personal career flows still pass alongside the co-op changes; server board/claim/close/sweep/persistence; client handshake, publish, claim injection, convoy join/close/reconcile; two-client loopback through the real server runtime; taxi/tow adapters; build and bundle layout; host updater safety (version compare, SHA-256, backup, path safety, untouched state). Live in-game testing on a real BeamMP server is still the host's job — see [coop/ACCEPTANCE.md](coop/ACCEPTANCE.md).

## Credits and licence

- **Original idea and foundation:** [Cargo Earth](https://github.com/themazzy/cargo-earth) by **themazzy** and its contributors — the career layer for BeamNG.Earth, jobs, economy, garage, phone UI, helper and everything that makes the single-player mod work. The original README is preserved in [docs/UPSTREAM_README.md](docs/UPSTREAM_README.md).
- **Co-op fork:** the shared dispatch board, convoys, taxi/tow board adapters, packaging/auto-update layer and co-op tests in this repository. This is a fan-made modified fork and is not the original Cargo Earth release; it is not affiliated with or endorsed by the original author.
- **Licence:** MIT, same as upstream — see [LICENSE](LICENSE). Original copyright and licence notices are preserved. If you redistribute or modify it, keep the MIT notice and credit the original Cargo Earth project.
- **Assets and helpers:** map data comes from Overture Maps / OpenStreetMap and the in-game helper by the original project; BeamNG.drive, BeamNG.Earth and BeamMP belong to their respective authors.
