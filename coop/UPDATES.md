# Publishing updates and the host auto-updater

Mod version `0.15.0-coop.3`, protocol `1`. Server plugin, server bundle and client mod update together; clients with a
different addon version are refused by the server (`Mod version not supported by this server`), so no old client can
take jobs on a new server.

## 1. Publish a new version (once per release)

`0.15.0-coop.3` is a pre-release pending live two-client acceptance. The release
workflow publishes pre-releases; the normal GitHub `/releases/latest` updater does
not install them. Download this trial manually from its tagged release page.
After acceptance, stable promotion is an explicit GitHub release decision.

1. Bump the version in all four places (the build fails with `VERSION_ERROR` if they differ):
   - `package.json` (and the two root `version` fields in `package-lock.json`),
   - `mod/cargo_earth/lua/ge/extensions/cargoEarth/core.lua` (`M.VERSION`),
   - `mod/cargo_earth/lua/ge/extensions/cargoEarth/coop.lua` (`coop.VERSION`),
   - `coop/server/CargoEarthCoop/main.lua` (`CE.config.addon`).
   `tests/phone.cjs` also checks core `M.VERSION == package.json` version.
2. Optionally change the helper's update-check repo in `helper/cargo_earth_helper.py` (`UPDATE_REPO`) to your GitHub
   fork so the phone's "Cargo Earth x.y.z is out" notice points at your releases (the stock helper only understands
   plain `vX.Y.Z` tags, so leave it or patch `version_tuple`/`newer` if you want co-op tags there).
3. Run `npm test`, `python -m unittest tests.test_coop_updater`, `npm run build`.
4. Commit, then tag and push:
   ```bash
   git tag v0.15.0-coop.3
    git push origin HEAD
    git push origin v0.15.0-coop.3
   ```
   `.github/workflows/coop-release.yml` runs tests + build and publishes a GitHub Release with ONE asset:
   `CargoEarthCoop-0.15.0-coop.3.zip` (everything inside) and English install instructions as the release body.
   No separate checksum asset is uploaded: GitHub shows the zip's SHA-256 next to the asset and exposes it as the
   asset `digest`, which the updater verifies automatically.
5. Players get the new client mod from the server's `Resources/Client` when they join (or install it manually); the host
   only needs the updater below (or extract the release bundle into the server directory once).

## 2. Host auto-updater (`coop/host-updater.py`)

Python 3.9+, standard library only. It reads `updater.json` (see `host-updater.example.json`, already set to
`topofarasakatower/cargo-earth-coop`):

| key | meaning |
|---|---|
| `server_dir` | BeamMP server directory (contains `Resources/`); relative paths are relative to the config file |
| `repo` | GitHub `OWNER/REPO` â€“ uses `https://api.github.com/repos/<repo>/releases/latest` |
| `feed_url` | alternative to `repo`: URL returning `{"version":"0.15.0-coop.3","url":"https://.../bundle.zip","sha256":"..."}` |
| `asset_name` | optional exact asset filename; default: `CargoEarthCoop-<version>.zip` (also accepts old `cargo-earth-coop-*.zip`) |
| `interval_seconds` | loop period (default 900 s, minimum 30) |
| `restart_command` | optional list, e.g. `["C:/BeamMP-Server/restart-server.cmd"]`; run in `server_dir` after an update |
| `keep_backups` | how many `coop-updater-backups/<old>__<new>__<time>/` backups to keep (default 3) |
| `log_file` | log path relative to the config file (default `coop-updater.log`) |

What it does on a new release: compares `X.Y.Z-coop.N` versions, downloads `CargoEarthCoop-<version>.zip`, verifies the
SHA-256 from the release asset's `digest` / `.sha256` asset (or the feed), checks the zip is safe and contains the plugin and client zip,
backs up the current `main.lua` and `Resources/Client/cargo_earth_coop_*.zip`, replaces the plugin and client zip
(removing old co-op client zips), and leaves `data/state.json`, other plugins and other client mods untouched. If
anything fails, the server files are not changed.

Usage:

```powershell
python host-updater.py --config updater.json --check   # report only
python host-updater.py --config updater.json --once    # check and update once
python host-updater.py --config updater.json --loop    # keep checking every interval_seconds
```

If `restart_command` is empty the server is not restarted automatically: restart BeamMP so it loads the new plugin
(clients receive the new client zip on join). To run it on Windows automatically every 15 minutes:

```powershell
schtasks /Create /TN "CargoEarthCoopUpdater" /SC MINUTE /MO 15 /F /TR "python \"$env:LOCALAPPDATA\CargoEarth\coop-updater\host-updater.py\" --config \"$env:LOCALAPPDATA\CargoEarth\coop-updater\updater.json\" --once"
```

Put `host-updater.py` and a filled `updater.json` (with your `OWNER/REPO` and the server path) into
`%LOCALAPPDATA%\CargoEarth\coop-updater\` first. Rollback: stop the server and copy the files from the newest
`coop-updater-backups/<...>/` folder back into the server directory.

## 3. Notes

- The updater replaces only the bundle's server plugin and co-op client zip; it does not update the BeamNG.Earth server
  package, BeamMP or the helper.
- GitHub's unauthenticated API allows 60 requests/hour per IP; the default 15-minute interval is far below that.
- `--force` re-applies the latest release even when the installed version is the same.
