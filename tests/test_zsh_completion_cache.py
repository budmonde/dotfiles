import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('zsh'), 'Zsh is required for startup validation')
class ZshCompletionCacheTests(unittest.TestCase):
    def test_fresh_interactive_shell_uses_only_the_xdg_cache(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            config = home / 'config'
            config.mkdir()
            (config / 'zsh').symlink_to(ROOT / 'config/zsh', target_is_directory=True)
            for name in ('shellenv', 'zshenv', 'zshrc'):
                (home / ('.' + name)).symlink_to(ROOT / 'config' / name)
            result = subprocess.run(
                [shutil.which('zsh'), '-ixc', ':'],
                env={'HOME': str(home), 'ZDOTDIR': str(home), 'TERM': 'dumb',
                     'PATH': os.defpath, 'XDG_CONFIG_HOME': str(config),
                     'XDG_DATA_HOME': str(home / 'data'),
                     'XDG_STATE_HOME': str(home / 'state'),
                     'XDG_CACHE_HOME': str(home / 'cache')},
                capture_output=True, text=True, timeout=20,
            )
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])
            self.assertEqual(list(home.glob('.zcompdump*')), [])
            self.assertTrue((home / 'cache/zsh/zcompdump').is_file())
