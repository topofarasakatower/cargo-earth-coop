# Cargo Earth Co-op - install instructions (English)

## What's new in 0.15.0-coop.2

- Fixed paid repairs on BeamNG.drive 0.41: a repair now resets the car's deformation in place, because the old `resetBroken()` call no longer exists in the game.
- A full repair no longer re-captures the still-damaged car as a new damage baseline, and "Make it drivable" / partial repairs keep the remaining damage's bill instead of leaving it at zero.
- Wheel and rim parts (`wheeldata`, `steelwheel`, `rim`, `rims`) are now covered by drivable-part repairs.

**Download ONE file: `CargoEarthCoop-<version>.zip`.** It contains everything: the BeamMP server plugin, the patched client mod for players, the host auto-updater and the docs. (Ignore GitHub's "Source code" links — you do not need them. No separate checksum download is needed; GitHub shows the file's SHA-256 next to the asset and the updater verifies it automatically.)

## Host (BeamMP server owner)

1. Download `CargoEarthCoop-<version>.zip`.
2. Extract it into your BeamMP server directory (the folder with `BeamMP-Server.exe`). After extracting you should have:
   - `Resources/Server/CargoEarthCoop/main.lua` — the co-op server plugin,
   - `Resources/Server/CargoEarthCoop/data/` — board state folder,
   - `Resources/Client/cargo_earth_coop_<version>.zip` — the patched client mod players receive,
   - `README.md`, `TECHNICAL.md`, `INSTALIAVIMAS-LT.md` (Lithuanian), `ACCEPTANCE.md`, `UPDATES.md`, `host-updater.py`, `host-updater.example.json`.
3. Keep your BeamNG.Earth server package as it is. Start or restart the BeamMP server from its folder.
4. Check the server log: `CargoEarthCoop` should load with no Lua errors. The board is saved to `Resources/Server/CargoEarthCoop/data/state.json` (relative to the server working directory; `.bak` and `.tmp` sit next to it). To reset the board, stop the server and delete those files; never delete the `data` folder itself.
5. Optional auto-updates: run `host-updater.py` with a filled `updater.json` (`repo: topofarasakatower/cargo-earth-coop`, `server_dir` = your BeamMP server folder). It checks the latest release, verifies it, backs up the old files and replaces the plugin + client zip without touching `state.json`. Details: `UPDATES.md`.

## Players

Each player needs BeamNG.drive, BeamMP, BeamNG.Earth (matching the server), the Cargo Earth helper (installed with the stock `CargoEarthSetup` or bundled with the mod) and the patched client mod.

- The server offers `cargo_earth_coop_<version>.zip` from `Resources/Client` through BeamMP when joining. If your BeamMP does not deliver it automatically, install that zip from the host's bundle into your BeamNG `mods` folder manually.
- Remove or disable the original `cargo_earth` mod. Never enable the original and the patched mod at the same time.
- In game: connect to the server, choose/resume your career, sit in your own car with no active job. On the phone open **Work** → **Co-op shared board** to see other players' offers and **Convoys**; press **Take** or **Join**. Payments, saves, garages and taxes stay on your own PC.

## Notes

- Version `0.15.0-coop.2`, protocol `1`. Server plugin and client mod must be from the same release; an outdated client sees "Mod version not supported by this server".
- Without the plugin (or in single-player) the mod behaves exactly like stock Cargo Earth.
- Credits: original Cargo Earth by themazzy and contributors (MIT); this is a fan-made co-op fork. See `README.md` and `LICENSE` in the bundle.
