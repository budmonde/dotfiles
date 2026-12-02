import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipIf(os.name == "nt", "Unix Go contract")
class GoPathContractTests(unittest.TestCase):
    def test_rejects_each_incorrect_go_path_independently(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            go = root / "go"
            go.write_text(
                '#!/bin/sh\ncase "$*" in\n'
                '  version) echo "go version go1.22.0 linux/arm64" ;;\n'
                '  "env GOPATH") printf "%s\\n" "$GOPATH" ;;\n'
                '  "env GOMODCACHE") printf "%s\\n" "$GOMODCACHE" ;;\n'
                '  *) exit 1 ;;\nesac\n'
            )
            go.chmod(0o755)
            (root / "gofmt").symlink_to(go)
            data, cache = root / "custom data", root / "custom cache"
            env = {
                **os.environ,
                "PATH": str(root) + os.pathsep + os.defpath,
                "XDG_DATA_HOME": str(data),
                "XDG_CACHE_HOME": str(cache),
                "GOPATH": str(data / "go"),
                "GOMODCACHE": str(cache / "go/mod"),
            }
            command = [
                sys.executable, str(ROOT / "envtest/envtest.py"), "--root", str(ROOT),
                "-c", str(ROOT / "recipes/10-dev/test.conf.yaml"),
                "-c", str(ROOT / "recipes/10-dev/unix.test.conf.yaml"), "--check", "go",
            ]
            for key, check in ((None, None), ("GOPATH", "workspace"),
                               ("GOMODCACHE", "module-cache")):
                with self.subTest(key=key):
                    fixture_env = {**env, **({key: str(root / "unrelated")} if key else {})}
                    result = subprocess.run(command, env=fixture_env, capture_output=True, text=True)
                    evidence = result.stdout + result.stderr
                    self.assertEqual(result.returncode, int(key is not None), evidence)
                    if check:
                        self.assertIn(check, evidence)
