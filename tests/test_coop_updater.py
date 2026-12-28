import hashlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = importlib.util.spec_from_file_location("coop_updater", os.path.join(ROOT, "coop", "host-updater.py"))
updater = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(updater)


def make_bundle(version, extra=None):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("Resources/Server/CargoEarthCoop/main.lua",
                   "CE.config = { proto = 1, addon = '%s' }\n" % version)
        z.writestr("Resources/Client/cargo_earth_coop_%s.zip" % version, b"fake client zip " + version.encode())
        z.writestr("Resources/Server/CargoEarthCoop/data/.keep", "keep\n")
        for name, data in (extra or {}).items():
            z.writestr(name, data)
    return buf.getvalue()


def make_server(version=None):
    d = tempfile.mkdtemp(prefix="coop-updater-test-")
    os.makedirs(os.path.join(d, "Resources", "Server", "CargoEarthCoop", "data"))
    os.makedirs(os.path.join(d, "Resources", "Client"))
    os.makedirs(os.path.join(d, "Resources", "Server", "OtherPlugin"))
    with open(os.path.join(d, "Resources", "Client", "other_mod.zip"), "wb") as f:
        f.write(b"other")
    with open(os.path.join(d, "Resources", "Server", "OtherPlugin", "main.lua"), "w") as f:
        f.write("keep")
    if version:
        with open(os.path.join(d, *updater.SERVER_PLUGIN.split("/")), "w") as f:
            f.write("CE.config = { proto = 1, addon = '%s' }\n" % version)
        with open(os.path.join(d, "Resources", "Client", "cargo_earth_coop_%s.zip" % version), "wb") as f:
            f.write(b"old client")
    with open(os.path.join(d, "Resources", "Server", "CargoEarthCoop", "data", "state.json"), "w") as f:
        json.dump({"schema": 1, "offers": [{"boardId": "7"}]}, f)
    return d


class UpdaterTests(unittest.TestCase):
    def tearDown(self):
        import shutil
        for d in getattr(self, "_dirs", []):
            shutil.rmtree(d, ignore_errors=True)

    def track(self, d):
        self._dirs = getattr(self, "_dirs", []) + [d]
        return d

    def test_versions(self):
        self.assertEqual(updater.version_tuple("v0.15.0-coop.2"), (0, 15, 0, 2))
        self.assertEqual(updater.version_tuple("0.15.0-coop.10"), (0, 15, 0, 10))
        self.assertIsNone(updater.version_tuple("v0.14.0"))
        self.assertIsNone(updater.version_tuple("garbage"))
        self.assertTrue(updater.is_newer("0.15.0-coop.2", "0.15.0-coop.1"))
        self.assertTrue(updater.is_newer("0.15.0-coop.10", "0.15.0-coop.2"))
        self.assertTrue(updater.is_newer("0.15.0-coop.1", None))
        self.assertFalse(updater.is_newer("0.15.0-coop.1", "0.15.0-coop.1"))
        self.assertFalse(updater.is_newer("0.15.0-coop.1", "0.15.0-coop.2"))

    def test_apply_bundle_keeps_state_and_other_mods(self):
        srv = self.track(make_server("0.15.0-coop.1"))
        bundle = self.track(tempfile.mkdtemp(prefix="coop-bundle-"))
        zp = os.path.join(bundle, "b.zip")
        with open(zp, "wb") as f:
            f.write(make_bundle("0.15.0-coop.2"))
        logs = []
        updater.apply_bundle(srv, zp, "0.15.0-coop.2", log=logs.append)
        self.assertEqual(updater.installed_version(srv), "0.15.0-coop.2")
        self.assertTrue(os.path.exists(os.path.join(srv, "Resources", "Client", "cargo_earth_coop_0.15.0-coop.2.zip")))
        self.assertFalse(os.path.exists(os.path.join(srv, "Resources", "Client", "cargo_earth_coop_0.15.0-coop.1.zip")))
        self.assertTrue(os.path.exists(os.path.join(srv, "Resources", "Client", "other_mod.zip")))
        self.assertTrue(os.path.exists(os.path.join(srv, "Resources", "Server", "OtherPlugin", "main.lua")))
        with open(os.path.join(srv, "Resources", "Server", "CargoEarthCoop", "data", "state.json")) as f:
            self.assertEqual(json.load(f)["offers"][0]["boardId"], "7")
        backups = os.listdir(os.path.join(srv, "coop-updater-backups"))
        self.assertEqual(len(backups), 1)
        bdir = os.path.join(srv, "coop-updater-backups", backups[0])
        self.assertTrue(os.path.exists(os.path.join(bdir, *updater.SERVER_PLUGIN.split("/"))))

    def test_unsafe_and_incomplete_bundles_rejected(self):
        srv = self.track(make_server("0.15.0-coop.1"))
        d = self.track(tempfile.mkdtemp())
        bad = os.path.join(d, "bad.zip")
        with open(bad, "wb") as f:
            f.write(make_bundle("0.15.0-coop.2", {"../evil.txt": "x"}))
        with self.assertRaises(ValueError) as cm:
            updater.apply_bundle(srv, bad, "0.15.0-coop.2")
        self.assertIn("unsafe", str(cm.exception))
        self.assertEqual(updater.installed_version(srv), "0.15.0-coop.1")
        missing = os.path.join(d, "missing.zip")
        with zipfile.ZipFile(missing, "w") as z:
            z.writestr("README.md", "x")
        with self.assertRaises(ValueError) as cm:
            updater.apply_bundle(srv, missing, "0.15.0-coop.2")
        self.assertIn("missing", str(cm.exception))

    def test_run_once_sha_and_update_cycle(self):
        srv = self.track(make_server("0.15.0-coop.1"))
        d = self.track(tempfile.mkdtemp())
        zp = os.path.join(d, "b.zip")
        data = make_bundle("0.15.0-coop.2")
        with open(zp, "wb") as f:
            f.write(data)
        sha = hashlib.sha256(data).hexdigest()
        cfg = {"server_dir": srv, "timeout_seconds": 5, "keep_backups": 3, "restart_command": []}
        logs = []
        release = {"version": "0.15.0-coop.2", "url": "https://example.invalid/b.zip", "sha256": "0" * 64}
        with self.assertRaises(RuntimeError) as cm:
            updater.run_once(cfg, log=logs.append, fetch=lambda c: release,
                             downloader=lambda url, dest: __import__("shutil").copyfile(zp, dest))
        self.assertIn("sha256 mismatch", str(cm.exception))
        self.assertEqual(updater.installed_version(srv), "0.15.0-coop.1")
        release["sha256"] = sha
        self.assertEqual(updater.run_once(cfg, log=logs.append, fetch=lambda c: release,
                                          downloader=lambda url, dest: __import__("shutil").copyfile(zp, dest)), "updated")
        self.assertEqual(updater.installed_version(srv), "0.15.0-coop.2")
        self.assertEqual(updater.run_once(cfg, log=logs.append, fetch=lambda c: release,
                                          downloader=lambda url, dest: self.fail("must not download when up to date")), "up_to_date")


if __name__ == "__main__":
    unittest.main()
