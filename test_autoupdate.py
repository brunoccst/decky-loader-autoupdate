import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("decky-autoupdate.sh")

FAKE_CURL = """#!/usr/bin/env bash
out=""; url=""
while [[ $# -gt 0 ]]; do
  case $1 in -o) out=$2; shift;; --max-time) shift;; http*) url=$1;; esac; shift
done
[[ -e $FAKE/offline ]] && exit 22
case $url in
  *api.github.com*) cat "$FAKE/releases.json";;
  *) echo "$url" >"$FAKE/installer_url"; cp "$FAKE/installer.sh" "$out";;
esac
"""

# Like Decky's installer: writes the version and flips the update channel.
FAKE_INSTALLER = """#!/usr/bin/env bash
[[ $SUDO_USER == deck ]] || exit 9
[[ -e $FAKE/broken ]] && exit 1
cp "$FAKE/installs" "$HB/services/.loader.version"
touch "$HB/services/PluginLoader"
echo '{"branch": 0, "other": true}' >"$HB/settings/loader.json"
"""


class AutoUpdateTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.hb = self.root / "home/homebrew"
        for d in ("home/homebrew/services", "home/homebrew/settings", "bin", "state"):
            (self.root / d).mkdir(parents=True)
        self.fake("curl", FAKE_CURL)
        self.fake("pgrep", '#!/bin/sh\n[ -e "$FAKE/game" ]\n')
        self.fake("systemctl", '#!/bin/sh\n[ ! -e "$FAKE/inactive" ]\n')
        self.fake("runuser", '#!/bin/sh\nshift 3\nexec "$@"\n')
        (self.root / "installer.sh").write_text(FAKE_INSTALLER)
        self.releases(("v3.3.0", False), ("v3.3.0-pre1", True))
        self.installed("v3.2.10")
        (self.hb / "services/PluginLoader").touch()

    def fake(self, name, body):
        path = self.root / "bin" / name
        path.write_text(body)
        path.chmod(0o755)

    def releases(self, *items):
        data = [{"tag_name": t, "prerelease": p} for t, p in items]
        (self.root / "releases.json").write_text(json.dumps(data))
        (self.root / "installs").write_text(items[0][0] + "\n")

    def installed(self, version):
        (self.hb / "services/.loader.version").write_text(version + "\n")

    def channel(self, branch):
        (self.hb / "settings/loader.json").write_text(json.dumps({"branch": branch}))

    def flag(self, name):
        (self.root / name).touch()

    def run_script(self):
        env = dict(
            os.environ,
            PATH=f"{self.root}/bin:{os.environ['PATH']}",
            FAKE=str(self.root),
            HB=str(self.hb),
            DECK_HOME=str(self.root / "home"),
            STATE_DIR=str(self.root / "state"),
            LOCK_FILE=str(self.root / "lock"),
            SETTLE_SECONDS="0",
        )
        return subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True)

    def assert_skips(self, message):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(message, result.stdout)
        self.assertFalse((self.root / "installer_url").exists())

    def assert_installs(self, installer="install_release.sh"):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(installer, (self.root / "installer_url").read_text())
        self.assertFalse((self.root / "state/pending").exists())

    def test_newer_version_installs(self):
        self.assert_installs()

    def test_same_version_skips(self):
        self.installed("v3.3.0")
        self.assert_skips("up to date")

    def test_never_downgrades(self):
        self.installed("v3.4.0")
        self.assert_skips("up to date")

    def test_stable_replaces_its_own_prerelease(self):
        self.installed("v3.3.0-pre1")
        self.assert_installs()

    def test_game_running_skips(self):
        self.flag("game")
        self.assert_skips("game is running")

    def test_offline_skips(self):
        self.flag("offline")
        self.assert_skips("unreachable")

    def test_uninstalled_decky_stays_uninstalled(self):
        (self.hb / "services/PluginLoader").unlink()
        self.assert_skips("not installed")

    def test_testing_build_skips(self):
        self.channel(2)
        self.assert_skips("testing build")

    def test_prerelease_channel(self):
        self.releases(("v3.4.0-pre1", True), ("v3.3.0", False))
        self.channel(1)
        self.assert_installs("install_prerelease.sh")

    def test_prerelease_channel_keeps_channel_when_stable_is_picked(self):
        self.channel(1)
        self.assert_installs("install_prerelease.sh")
        settings = json.loads((self.hb / "settings/loader.json").read_text())
        self.assertEqual(settings, {"branch": 1, "other": True})

    def test_failed_install_retries(self):
        self.flag("broken")
        self.assertNotEqual(self.run_script().returncode, 0)
        (self.root / "broken").unlink()
        # A half-done install leaves neither file.
        (self.hb / "services/.loader.version").unlink()
        (self.hb / "services/PluginLoader").unlink()
        self.assert_installs()

    def test_not_running_after_install_retries(self):
        self.flag("inactive")
        result = self.run_script()
        self.assertIn("not running", result.stderr)
        (self.root / "inactive").unlink()
        self.assert_installs()


if __name__ == "__main__":
    unittest.main()
