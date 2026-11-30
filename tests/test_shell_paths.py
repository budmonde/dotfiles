import os
import shutil
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class ShellPathTests(unittest.TestCase):
    def run_shell(self, shell, script, **environment):
        return subprocess.run(
            [shell, "-c", '. "$FUNCTIONS"\n' + script],
            env={**os.environ, "FUNCTIONS": str(ROOT / "config/shell/functions.sh"), **environment},
            check=True, text=True, capture_output=True,
        ).stdout

    def shells(self):
        return [shell for name in ("bash", "zsh") if (shell := shutil.which(name))]

    def test_variants_preserve_duplicates_and_order(self):
        for shell in self.shells():
            for prefix, variable in (
                ("path", "PATH"), ("manpath", "MANPATH"),
                ("infopath", "INFOPATH"), ("ldlibpath", "LD_LIBRARY_PATH"),
            ):
                with self.subTest(shell=shell, variable=variable):
                    script = f'''{variable}='/first:/repeat:/last'
{prefix}_append /repeat
{prefix}_prepend /repeat
printf '%s' "${variable}"'''
                    self.assertEqual(self.run_shell(shell, script), '/repeat:/first:/repeat:/last:/repeat')

    def test_generic_helper_handles_unset_values_and_literal_shell_characters(self):
        entry = '/spaces and quotes\'"/$literal/$(false)/*'
        for shell in self.shells():
            with self.subTest(shell=shell):
                output = self.run_shell(shell, '''unset CUSTOM_PATH
path_update CUSTOM_PATH append "$ENTRY"
path_update CUSTOM_PATH prepend "$ENTRY"
"$PYTHON" -c 'import os; print(os.environ["CUSTOM_PATH"], end="")'
''', ENTRY=entry, PYTHON=shutil.which('python3'))
                self.assertEqual(output, entry + ':' + entry)

    def test_removal_remains_explicit(self):
        for shell in self.shells():
            with self.subTest(shell=shell):
                self.assertEqual(self.run_shell(shell, '''CUSTOM_PATH='/first:/repeat:/last:/repeat'
path_update CUSTOM_PATH remove /repeat
printf '%s' "$CUSTOM_PATH"
'''), '/first:/last')


if __name__ == "__main__":
    unittest.main()
