import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipIf(os.name == "nt", "Unix TeX Live contract")
class TexPathContractTests(unittest.TestCase):
    def test_rejects_a_latex_executable_earlier_on_path(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            texlive = root / "managed texlive"
            managed_bin = texlive / "bin/aarch64-linux"
            shadow_bin = root / "shadow"
            for bin_dir in (managed_bin, shadow_bin):
                bin_dir.mkdir(parents=True)
                engine = bin_dir / "pdftex"
                engine.write_text('#!/bin/sh\necho "pdfTeX (TeX Live fixture)"\n')
                engine.chmod(0o755)
                (bin_dir / "latex").symlink_to(engine)
            (managed_bin / "xelatex").symlink_to(managed_bin / "pdftex")
            command = [
                sys.executable, str(ROOT / "envtest/envtest.py"), "--root", str(ROOT),
                "-c", str(ROOT / "recipes/40-research/test.conf.yaml"),
                "-c", str(ROOT / "recipes/40-research/unix.test.conf.yaml"),
                "--check", "latex",
            ]
            for shadow_first in (False, True):
                with self.subTest(shadow_first=shadow_first):
                    paths = (shadow_bin, managed_bin) if shadow_first else (managed_bin, shadow_bin)
                    env = {
                        **os.environ,
                        "PATH": os.pathsep.join([*(str(path) for path in paths), os.defpath]),
                        "TEXLIVE_DIR": str(texlive),
                    }
                    result = subprocess.run(command, env=env, capture_output=True, text=True)
                    evidence = result.stdout + result.stderr
                    self.assertEqual(result.returncode, int(shadow_first), evidence)
                    if shadow_first:
                        self.assertIn("managed-latex", evidence)
