# Cargo Earth Co-op

**A co-op fork of [Cargo Earth](https://github.com/themazzy/cargo-earth) for BeamNG.drive + BeamNG.Earth + BeamMP.**

Cargo Earth turns the real world in BeamNG.Earth into a delivery career: you drive real streets, pick up food, freight, tow jobs or passengers, earn money, repair and trade cars, and grow your own firm. **Cargo Earth Co-op** keeps each career and save personal while letting a crew work on one canonical shared job with a server-owned stage and revision.

![Cargo Earth Co-op overview](docs/coop/screenshots/overview.png)

## What this fork adds

The original career foundation is retained, with a co-op layer, phone improvements and optional cosmetic environment controls.

> **New test release:** [v0.15.0-coop.3](https://github.com/topofarasakatower/cargo-earth-coop/releases/tag/v0.15.0-coop.3) is a pre-release. Download it directly; `/releases/latest` and the normal updater remain on the stable release. Live two-client acceptance, tuning checkout and hardware performance checks are still pending.

- **Your save stays yours.** Wallet, cars, garage, home, licences, taxes, debts, reputation and progress are saved locally in your BeamNG profile. Nothing about your personal career is stored on the server.
- **Shared dispatch board.** While idle and in your own car, you publish eligible offers. The crew joins the same canonical job ID and follows one server-owned stage/revision instead of receiving independent copies.
- **Personal wallets.** On delivery, the server creates an idempotent grant for each crew member. The contract total is divided equally; any whole-unit remainder goes to the leader. Each client applies only its own grant to its local career.
- **Co-op Marketplace.** A separate phone view lists bounded public vehicle summaries. Vehicle payloads are allowlisted; the buyer imports before commit, and the buyer debit/seller credit are applied locally with transaction-specific idempotency. Wallets and career saves never go to the server. The local used/new/trailer markets are unchanged.
- **Crew and recovery.** The Work screen shows crew names, roles, connection status and next action. Rejoining resynchronizes the canonical job and safely replays unacknowledged grants.
- **Phone apps.** Distinct icons and phone-contained panels, Marketplace photos, custom tuning, and a Progress app for ranks, bonuses, freight unlocks and firm requirements.
- **Optional Environment controls.** Personal cosmetic snowfall and experimental synchronized Ghost Traffic. One elected source, one 900 m zone, at most 150 non-colliding ghosts; no private replacement traffic for distant clients. Original Snow Anywhere / Ghost Traffic mods and matching solo-prepared caches are separate prerequisites. Native controllers must be off; controls start off each session.
- **Server authority has limits.** Membership, legal stage changes, revisions and grant idempotency are validated. BeamMP events do not prove that a player physically drove to a pickup or delivery; shared progress is coordinated, not cheat-proof.
- **Personal solo career.** Solo job payouts and saves stay local. Phone improvements remain available without BeamMP; shared traffic waits for a compatible server instead of falling back to independent multiplayer traffic. Never enable the original `cargo_earth` mod and this patched mod together.
- **Hands-off updates.** A push of a version tag makes GitHub Actions build and publish the host bundle; the host server can run a small Python auto-updater that downloads and applies new releases, and players receive the updated client mod from the server's `Resources/Client`.

## Screenshots

These are renders of the actual phone UI (`mod/cargo_earth/ui/modules/apps/CargoEarthPhone/app.js`) with sample co-op data â€” no game window needed to check the layout.

| Shared board and convoys | Taxi rides on the board | Active job (stock flow) |
|---|---|---|
| ![Shared board](docs/coop/screenshots/phone-board.png) | ![Taxi board](docs/coop/screenshots/phone-taxi.png) | ![Active job](docs/coop/screenshots/phone-active.png) |

On the Work tab you get the **Co-op shared board** card (online players, open offers, **Take**, **Refresh offers**, notices such as "Job was already taken" or "Co-op server unavailable") and the **Convoys** list with **Join** buttons. The right screen is the normal stock delivery screen â€” co-op jobs run through the same pickup, delivery, timer and payout flow.

## Install (players and host)

> **Download ONE file from [Releases](https://github.com/topofarasakatower/cargo-earth-coop/releases/latest): `CargoEarthCoop-<version>.zip`.** It contains everything â€” the server plugin, the patched client mod, the host auto-updater and the docs. Ignore GitHub's auto-generated "Source code" links and do not download separate checksum files: SHA-256 is shown next to the asset by GitHub and checked automatically by the updater. Do not use the stock Cargo Earth release downloads for the co-op mod â€” those are the original single-player mod and installer by themazzy.

### Host (BeamMP server owner)

1. Download the latest `CargoEarthCoop-<version>.zip` from [Releases](https://github.com/topofarasakatower/cargo-earth-coop/releases/latest).
2. Extract it into your BeamMP server directory (where `BeamMP-Server.exe` lives). It places:
   - `Resources/Server/CargoEarthCoop/main.lua` â€” the co-op server plugin (one file),
   - `Resources/Server/CargoEarthCoop/data/` â€” board state directory,
   - `Resources/Client/cargo_earth_coop_<version>.zip` â€” the patched client mod for players.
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
   |  publish offers, join one shared job, report stage/result
   â–¼
BeamMP events with JSON payloads
   â–¼
CargoEarthCoop server plugin: board, canonical shared jobs, crew, grants, presence, TTL sweep, state.json
```

- Job descriptions and coordination state travel over the network; payment IDs and personal career data stay local. The server sends each member only their own pending grant.
- Claim/join and stage changes are validated against canonical server state. Delivery grants use stable IDs so reconnects and retries cannot credit the same wallet twice.
- Protocol version is `1`; mod version is `0.15.0-coop.3`. A client with a different addon version is refused by the server with a phone notice.
- Server state is atomic written (`state.json` + `.bak` fallback) and survives restarts. See [coop/README.md](coop/README.md) for the full event and config tables.

## Releases and updates

- Build locally: `npm install`, `npm run build` â†’ `dist/CargoEarthCoop-<version>/` and `dist/CargoEarthCoop-<version>.zip` (client zip + server bundle, version consistency checked).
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

Covered: personal career flows and unchanged solo completion; canonical shared-job stage fanout, reconnect, split wallet grants and idempotent retries; Marketplace listing validation, bounded transfer relay, local idempotent settlement/recovery and phone view; legacy board/convoy paths; taxi/tow adapters; build and bundle layout; host updater safety. Live in-game testing on a real BeamMP server is still the host's job - see [coop/ACCEPTANCE.md](coop/ACCEPTANCE.md).

## Credits and licence

- **Original idea and foundation:** [Cargo Earth](https://github.com/themazzy/cargo-earth) by **themazzy** and its contributors â€” the career layer for BeamNG.Earth, jobs, economy, garage, phone UI, helper and everything that makes the single-player mod work. The original README is preserved in [docs/UPSTREAM_README.md](docs/UPSTREAM_README.md).
- **Co-op fork:** the shared dispatch board, convoys, taxi/tow board adapters, packaging/auto-update layer and co-op tests in this repository. This is a fan-made modified fork and is not the original Cargo Earth release; it is not affiliated with or endorsed by the original author.
- **Licence:** MIT, same as upstream â€” see [LICENSE](LICENSE). Original copyright and licence notices are preserved. If you redistribute or modify it, keep the MIT notice and credit the original Cargo Earth project.
- **Assets and helpers:** map data comes from Overture Maps / OpenStreetMap and the in-game helper by the original project; BeamNG.drive, BeamNG.Earth and BeamMP belong to their respective authors.
