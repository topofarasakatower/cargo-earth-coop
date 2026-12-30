# Cargo Earth Co-op 0.15.0-coop.3 - pre-release

## What's new in 0.15.0-coop.3

- Shared dispatch now creates one canonical shared job with a server-owned stage and revision for the crew.
- Delivery pay is split into individually addressed, idempotent grants for personal wallets; the leader receives any integer remainder.
- Reconnects resynchronize crew state and replay unacknowledged grants safely. Personal careers and solo payouts remain local and unchanged.
- The server validates membership, legal transitions and grant delivery; client-reported physical milestones are not cheat-proof evidence.
- Phone Marketplace with vehicle preview photos, custom tuning, distinct app icons and phone-contained screens.
- A new **Progress** app shows career rank, the next goal, work bonuses, freight unlocks and firm requirements.
- **Settings > Environment** controls optional cosmetic snowfall and Ghost Traffic integration.
- Experimental synchronized traffic: one elected source sends the same vehicle IDs, models, paints and positions through the server. One shared 900 m source zone, up to 150 non-colliding ghosts; distant players do not receive a separate private stream.

## Testing status and optional mods

This is a **pre-release**, not a stable automatic update. Automated career, phone, co-op, traffic relay/render and updater tests pass with simulated game adapters. The new features have **not completed live two-client BeamMP acceptance**, real tuning checkout or hardware performance testing. See the bundled `ACCEPTANCE.md`.

- Update the **server and every client together**. Old local test builds also used version `.3`; replace their files, not just compare version strings.
- Snow Anywhere by duckstz and Ghost Traffic by Loupp are optional, separately installed originals; their implementation and assets are **not bundled**.
- Prepare Ghost Traffic's matching vehicle caches in **solo**, then turn its native controller off before using Cargo's controls. Snow's native controller must also be off.
- Snow is personal precipitation only: no changed grip, ice, road cover or shared weather.
- Ghost traffic remains cosmetic, without collisions or physical AI vehicles. It starts off each session and can be disabled from Settings. An old/missing server waits instead of silently creating independent multiplayer traffic.
- Traffic synchronization is not cheat-proof physical simulation. Source changes and streamed-road rebuilds can briefly clear the visuals.
- GitHub's `/releases/latest` and the normal host updater skip this pre-release. Download it from this release page and install manually.

## Download and installation

**Download ONE file: `CargoEarthCoop-<version>.zip`.** It contains the BeamMP server plugin, the patched client mod for players, the host auto-updater and the docs. Optional third-party mods are separate. Ignore GitHub's "Source code" links; you do not need them. GitHub shows the file's SHA-256 next to the asset.

## Host (BeamMP server owner)

1. Download `CargoEarthCoop-<version>.zip`.
2. Extract it into your BeamMP server directory (the folder with `BeamMP-Server.exe`). After extracting you should have:
   - `Resources/Server/CargoEarthCoop/main.lua` - the co-op server plugin,
   - `Resources/Server/CargoEarthCoop/data/` - board state folder,
   - `Resources/Client/cargo_earth_coop_<version>.zip` - the patched client mod players receive,
   - `README.md`, `TECHNICAL.md`, `INSTALIAVIMAS-LT.md` (Lithuanian), `ACCEPTANCE.md`, `UPDATES.md`, `host-updater.py`, `host-updater.example.json`.
3. Keep your BeamNG.Earth server package as it is. Start or restart the BeamMP server from its folder.
4. Check the server log: `CargoEarthCoop` should load with no Lua errors. The board is saved to `Resources/Server/CargoEarthCoop/data/state.json` (relative to the server working directory; `.bak` and `.tmp` sit next to it). To reset the board, stop the server and delete those files; never delete the `data` folder itself.
5. Do not enable the normal host updater for this trial: it targets the latest stable release, not this pre-release. Future stable updates can use `host-updater.py`; see `UPDATES.md`.

## Players

Each player needs BeamNG.drive, BeamMP, BeamNG.Earth (matching the server), the Cargo Earth helper (installed with the stock `CargoEarthSetup` or bundled with the mod) and the patched client mod.

- The server offers `cargo_earth_coop_<version>.zip` from `Resources/Client` through BeamMP when joining. If your BeamMP does not deliver it automatically, install that zip from the host's bundle into your BeamNG `mods` folder manually.
- Remove or disable the original `cargo_earth` mod. Never enable the original and the patched mod at the same time.
- In game: connect to the server, choose/resume your career, sit in your own car with no active job. On the phone open **Work > Co-op shared board** to see other players' offers and **Convoys**; press **Take** or **Join**. Payments, saves, garages and taxes stay on your own PC.

## Notes

- Version `0.15.0-coop.3`, protocol `1`. Server plugin and client mod must be from the same release; an outdated client sees "Mod version not supported by this server".
- Personal careers and solo payouts remain local. The new phone UI is also available in solo; multiplayer traffic waits for a compatible server instead of falling back to private traffic.
- Credits: original Cargo Earth by themazzy and contributors (MIT); this is a fan-made co-op fork. See `README.md` and `LICENSE` in the bundle.
