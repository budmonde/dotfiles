import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[1]
NPM = shutil.which("npm")


@unittest.skipUnless(NPM and os.name != "nt", "requires npm and a Unix shell")
class NpmCacheTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="dotfiles-npm-cache-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.home = self.root / "home"
        self.project = self.root / "project"
        self.home.mkdir()
        self.project.mkdir()
        self.environment = {
            key: value for key, value in os.environ.items()
            if not key.lower().startswith("npm_config_")
            and key not in {"XDG_CACHE_HOME", "IS_WSL", "WSL_DISTRO_NAME"}
        }
        self.environment.update(
            HOME=str(self.home),
            NPM_CONFIG_USERCONFIG=str(REPO_ROOT / "config/npm/npmrc"),
            NPM_CONFIG_GLOBALCONFIG=str(self.root / "no-global-npmrc"),
            NPM_CONFIG_UPDATE_NOTIFIER="false",
        )

    def cache(self):
        result = subprocess.run(
            [NPM, "config", "get", "cache"], cwd=self.project,
            env=self.environment, capture_output=True, text=True, check=True,
        )
        return Path(result.stdout.strip())

    def test_missing_xdg_cache_uses_home_fallback(self):
        self.assertEqual(self.cache(), self.home / ".cache/npm")
        self.assertEqual(list(self.project.iterdir()), [])

    def test_empty_xdg_cache_uses_home_fallback(self):
        self.environment["XDG_CACHE_HOME"] = ""
        self.assertEqual(self.cache(), self.home / ".cache/npm")

    def test_shared_environment_preserves_custom_xdg_cache_in_child(self):
        cache = self.root / "custom cache"
        self.environment.update(
            XDG_CONFIG_HOME=str(self.root / "config"),
            XDG_DATA_HOME=str(self.root / "data"),
            XDG_STATE_HOME=str(self.root / "state"),
            XDG_CACHE_HOME=str(cache),
        )
        result = subprocess.run(
            ["bash", "--noprofile", "--norc", "-c",
             '. "$1"; unset XDG_CACHE_HOME; exec "$2" config get cache',
             "npm-cache-test", str(REPO_ROOT / "config/shell/external.sh"), NPM],
            cwd=self.project, env=self.environment,
            capture_output=True, text=True, check=True,
        )
        self.assertEqual(Path(result.stdout.strip()), cache / "npm")
        self.assertEqual(list(self.project.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
