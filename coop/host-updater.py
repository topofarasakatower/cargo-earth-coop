#!/usr/bin/env python3
"""Cargo Earth Co-op host auto-updater (Python 3.9+, standard library only).

Checks a release feed (GitHub Releases for owner/repo, or a custom JSON feed), downloads the newest host bundle,
verifies its SHA-256 when published, backs up the current server files and applies the bundle to a BeamMP server
directory (plugin + client zip; other plugins, other client zips and the board state are never touched).

    python host-updater.py --config updater.json --once
    python host-updater.py --config updater.json --loop
    python host-updater.py --check --config updater.json
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zipfile

USER_AGENT = "cargo-earth-coop-host-updater/1"
SERVER_PLUGIN = "Resources/Server/CargoEarthCoop/main.lua"
CLIENT_PREFIX = "Resources/Client/cargo_earth_coop_"
VERSION_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)-coop\.(\d+)$")
ADDON_RE = re.compile(r"proto\s*=\s*1\s*,\s*addon\s*=\s*'([^']+)'")
DEFAULT_CONFIG = {
    "server_dir": ".",
    "repo": "",
    "feed_url": "",
    "interval_seconds": 900,
    "timeout_seconds": 60,
    "restart_command": [],
    "keep_backups": 3,
    "log_file": "coop-updater.log",
    "asset_name": "",
}


def version_tuple(v):
    """'v0.15.0-coop.2' -> (0, 15, 0, 2); None when it is not a co-op release version."""
    m = VERSION_RE.match(str(v or "").strip())
    if not m:
        return None
    return tuple(int(x or 0) for x in m.groups())


def is_newer(candidate, current):
    a, b = version_tuple(candidate), version_tuple(current)
    return bool(a and (b is None or a > b))


def installed_version(server_dir):
    path = os.path.join(server_dir, *SERVER_PLUGIN.split("/"))
    try:
        with open(path, encoding="utf-8") as f:
            m = ADDON_RE.search(f.read())
        return m.group(1) if m else None
    except OSError:
        return None


def load_config(path):
    with open(path, encoding="utf-8") as f:
        raw = json.load(f)
    if not isinstance(raw, dict):
        raise ValueError("config must be a JSON object")
    cfg = dict(DEFAULT_CONFIG)
    cfg.update(raw)
    base = os.path.dirname(os.path.abspath(path))
    if not os.path.isabs(cfg["server_dir"]):
        cfg["server_dir"] = os.path.normpath(os.path.join(base, cfg["server_dir"]))
    if not cfg["repo"] and not cfg["feed_url"]:
        raise ValueError("config needs either 'repo' (owner/name) or 'feed_url'")
    if isinstance(cfg["restart_command"], str):
        cfg["restart_command"] = [cfg["restart_command"]]
    if not isinstance(cfg["restart_command"], list):
        raise ValueError("restart_command must be a list of arguments (or empty)")
    return cfg


def http_get(url, timeout, headers=None, binary=False):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, **(headers or {})})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = resp.read()
    return data if binary else data.decode("utf-8")


def fetch_release(cfg):
    """Returns {version, url, sha256}. GitHub Releases or a custom JSON feed {version, url, sha256}."""
    timeout = cfg["timeout_seconds"]
    if cfg["feed_url"]:
        data = json.loads(http_get(cfg["feed_url"], timeout))
        version = str(data.get("version") or "").lstrip("v")
        url = str(data.get("url") or "")
        if not version_tuple(version) or not url:
            raise ValueError("feed_url answer needs version (x.y.z-coop.n) and url")
        return {"version": version, "url": url, "sha256": (data.get("sha256") or "").lower() or None}
    api = f"https://api.github.com/repos/{cfg['repo']}/releases/latest"
    data = json.loads(http_get(api, timeout, {"Accept": "application/vnd.github+json"}))
    version = str(data.get("tag_name") or data.get("name") or "").lstrip("v")
    if not version_tuple(version):
        raise ValueError(f"latest GitHub release is not a co-op version: {data.get('tag_name')!r}")
    assets = data.get("assets") or []
    wanted = cfg["asset_name"]
    zips = [a for a in assets if str(a.get("name", "")).lower().endswith(".zip")
            and (wanted == a.get("name") if wanted else re.match(r"^cargo[-_]?earth[-_]?coop", str(a.get("name", "")), re.I))]
    if not zips:
        # any release zip as a fallback (single-asset bundles)
        zips = [a for a in assets if str(a.get("name", "")).lower().endswith(".zip")]
    if not zips:
        raise ValueError(f"release {version} has no bundle zip asset")
    asset = zips[0]
    sha = None
    digest = str(asset.get("digest") or "")
    if digest.startswith("sha256:"):
        sha = digest[7:].lower()
    for a in assets:
        if str(a.get("name", "")) == asset.get("name", "") + ".sha256":
            text = http_get(a.get("browser_download_url"), timeout)
            token = text.strip().split()[0] if text.strip() else ""
            if re.fullmatch(r"[0-9a-fA-F]{64}", token):
                sha = token.lower()
            break
    return {"version": version, "url": asset.get("browser_download_url"), "sha256": sha}


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def download(url, dest, timeout):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp, open(dest, "wb") as out:
        shutil.copyfileobj(resp, out)


def bundle_members(zip_path):
    """Validates a host bundle zip: returns {name: ZipInfo} or raises ValueError. Rejects unsafe paths."""
    try:
        z = zipfile.ZipFile(zip_path)
    except (OSError, zipfile.BadZipFile) as e:
        raise ValueError(f"not a valid zip: {e}")
    bad = z.testzip()
    if bad:
        raise ValueError(f"corrupt zip entry: {bad}")
    names = {}
    for info in z.infolist():
        name = info.filename.replace("\\", "/")
        if name.startswith("/") or re.match(r"^[A-Za-z]:", name) or ".." in name.split("/"):
            raise ValueError(f"unsafe zip path: {info.filename}")
        if not info.is_dir():
            names[name] = info
    if SERVER_PLUGIN not in names:
        raise ValueError(f"bundle is missing {SERVER_PLUGIN}")
    if not any(n.startswith(CLIENT_PREFIX) and n.endswith(".zip") for n in names):
        raise ValueError("bundle is missing Resources/Client/cargo_earth_coop_<ver>.zip")
    return names


def prune_backups(backup_root, keep):
    try:
        dirs = sorted(d for d in os.listdir(backup_root) if os.path.isdir(os.path.join(backup_root, d)))
    except OSError:
        return
    for d in dirs[:-keep] if keep > 0 and len(dirs) > keep else []:
        shutil.rmtree(os.path.join(backup_root, d), ignore_errors=True)


def apply_bundle(server_dir, zip_path, version, log=print, keep_backups=3):
    """Applies a host bundle to server_dir. Keeps data/state.json, other plugins and other client mods."""
    names = bundle_members(zip_path)
    server_dir = os.path.abspath(server_dir)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    old = installed_version(server_dir) or "none"
    backup_dir = os.path.join(server_dir, "coop-updater-backups", f"{old}__{version}__{stamp}")
    os.makedirs(os.path.join(backup_dir, "Resources", "Server", "CargoEarthCoop"), exist_ok=True)
    os.makedirs(os.path.join(backup_dir, "Resources", "Client"), exist_ok=True)
    plugin = os.path.join(server_dir, *SERVER_PLUGIN.split("/"))
    if os.path.exists(plugin):
        shutil.copy2(plugin, os.path.join(backup_dir, *SERVER_PLUGIN.split("/")))
    client_dir = os.path.join(server_dir, "Resources", "Client")
    os.makedirs(client_dir, exist_ok=True)
    for name in sorted(os.listdir(client_dir)):
        if name.startswith("cargo_earth_coop_") and name.endswith(".zip"):
            shutil.copy2(os.path.join(client_dir, name), os.path.join(backup_dir, "Resources", "Client", name))
    with zipfile.ZipFile(zip_path) as z:
        # plugin first, then the client zip(s): atomic per-file replace via a temporary file in the same folder
        for rel, info in names.items():
            target = None
            if rel == SERVER_PLUGIN:
                target = plugin
            elif rel.startswith(CLIENT_PREFIX) and rel.endswith(".zip"):
                target = os.path.join(server_dir, *rel.split("/"))
            elif rel == "Resources/Server/CargoEarthCoop/data/.keep":
                target = os.path.join(server_dir, *rel.split("/"))
            if target is None:
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            tmp = target + ".coop-new"
            with z.open(info) as src, open(tmp, "wb") as dst:
                shutil.copyfileobj(src, dst)
            os.replace(tmp, target)
    # remove old co-op client zips (never other mods)
    new_clients = {os.path.basename(n) for n in names if n.startswith(CLIENT_PREFIX) and n.endswith(".zip")}
    for name in sorted(os.listdir(client_dir)):
        if name.startswith("cargo_earth_coop_") and name.endswith(".zip") and name not in new_clients:
            os.remove(os.path.join(client_dir, name))
    os.makedirs(os.path.join(server_dir, "Resources", "Server", "CargoEarthCoop", "data"), exist_ok=True)
    prune_backups(os.path.join(server_dir, "coop-updater-backups"), keep_backups)
    log(f"applied {version}: {SERVER_PLUGIN} + {', '.join(sorted(new_clients))}; backup {backup_dir}")
    return backup_dir


def make_logger(cfg):
    log_path = cfg["log_file"]
    if log_path and not os.path.isabs(log_path):
        log_path = os.path.join(os.path.dirname(os.path.abspath(cfg.get("_path", "updater.json"))), log_path)
    def log(msg):
        line = time.strftime("%Y-%m-%d %H:%M:%S ") + str(msg)
        print(line, flush=True)
        if log_path:
            try:
                with open(log_path, "a", encoding="utf-8") as f:
                    f.write(line + "\n")
            except OSError:
                pass
    return log


def run_once(cfg, log=print, force=False, no_restart=False, dry_run=False, fetch=None, downloader=None):
    """One check/update cycle. Returns 'up_to_date' or 'updated' (or 'available' with dry_run)."""
    server_dir = cfg["server_dir"]
    if not os.path.isdir(server_dir):
        raise ValueError(f"server_dir does not exist: {server_dir}")
    current = installed_version(server_dir)
    release = (fetch or fetch_release)(cfg)
    latest = release["version"]
    log(f"installed {current or 'none'}, latest {latest}")
    if not force and not is_newer(latest, current):
        log("up to date")
        return "up_to_date"
    if dry_run:
        log(f"update available: {current or 'none'} -> {latest}")
        return "available"
    tmpdir = tempfile.mkdtemp(prefix="coop-updater-")
    try:
        zip_path = os.path.join(tmpdir, "bundle.zip")
        try:
            (downloader or (lambda url, dest: download(url, dest, cfg["timeout_seconds"])))(release["url"], zip_path)
        except (urllib.error.URLError, OSError) as e:
            raise RuntimeError(f"download failed: {e}")
        if release.get("sha256"):
            got = sha256_file(zip_path)
            if got.lower() != release["sha256"].lower():
                raise RuntimeError(f"sha256 mismatch: expected {release['sha256']}, got {got}")
        apply_bundle(server_dir, zip_path, latest, log=log, keep_backups=int(cfg.get("keep_backups", 3)))
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)
    cmd = cfg.get("restart_command") or []
    if cmd and not no_restart:
        log("restarting server: " + " ".join(cmd))
        rc = subprocess.run(cmd, cwd=server_dir, shell=isinstance(cmd, str)).returncode
        log(f"restart command exited {rc}")
    elif cmd:
        log("restart skipped (--no-restart)")
    else:
        log("restart_command is empty: restart the BeamMP server to load the new plugin")
    return "updated"


def main(argv=None):
    ap = argparse.ArgumentParser(description="Cargo Earth Co-op host auto-updater")
    ap.add_argument("--config", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "updater.json"))
    ap.add_argument("--once", action="store_true", help="check and update once, then exit (default)")
    ap.add_argument("--loop", action="store_true", help="keep checking every interval_seconds")
    ap.add_argument("--check", action="store_true", help="only report whether an update is available")
    ap.add_argument("--force", action="store_true", help="apply even when the installed version is the same or newer")
    ap.add_argument("--no-restart", action="store_true", help="do not run restart_command")
    args = ap.parse_args(argv)
    cfg = load_config(args.config)
    cfg["_path"] = args.config
    log = make_logger(cfg)
    while True:
        try:
            run_once(cfg, log=log, force=args.force, no_restart=args.no_restart, dry_run=args.check)
        except Exception as e:  # keep the loop alive on network/feed errors; log the reason
            log(f"ERROR: {e}")
            if not args.loop:
                return 1
        if not args.loop:
            return 0
        time.sleep(max(30, int(cfg["interval_seconds"])))


if __name__ == "__main__":
    sys.exit(main())
