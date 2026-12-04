import atexit
import errno
import os
import runpy
import sys
import tempfile
import unittest
from importlib.machinery import ModuleSpec
from pathlib import Path
from types import ModuleType
from unittest.mock import Mock, call, patch


STARTUP = Path(__file__).resolve().parents[1] / "config/python/pythonrc"
PDBRC = STARTUP.with_name("pdbrc")


class PythonHistoryTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.history = Path(temporary.name) / "history"
        self.history.write_bytes(b"legacy history\n")

        self.readline = Mock()
        self.readline.__doc__ = ""
        self.readline.__spec__ = ModuleSpec("readline", loader=None)
        self.readline.backend = "readline"
        modules = {"readline": self.readline, "rlcompleter": ModuleType("rlcompleter")}
        env = {"PYTHONHISTFILE": str(self.history), "XDG_STATE_HOME": temporary.name}
        for context in (patch.dict(sys.modules, modules), patch.dict(os.environ, env),
                        patch.object(atexit, "register")):
            context.start()
            self.addCleanup(context.stop)
        self.register = atexit.register

    def test_editline_uses_companion_for_incompatible_history(self):
        self.readline.backend = "editline"
        self.readline.read_history_file.side_effect = [
            OSError(errno.EINVAL, "Invalid history format"),
            FileNotFoundError(),
        ]
        companion = str(self.history) + ".editline"

        scope = runpy.run_path(str(STARTUP))

        self.assertEqual(scope["histfile"], companion)
        self.assertEqual(os.environ["PYTHONHISTFILE"], companion)
        self.assertEqual(self.readline.read_history_file.call_args_list,
                         [call(str(self.history)), call(companion)])
        self.register.assert_called_once_with(self.readline.write_history_file, companion)
        self.assertEqual(self.history.read_bytes(), b"legacy history\n")

    def test_readable_history_keeps_configured_path(self):
        for backend in ("readline", "editline"):
            with self.subTest(backend=backend):
                self.readline.backend = backend
                self.register.reset_mock()

                scope = runpy.run_path(str(STARTUP))

                self.assertEqual(scope["histfile"], str(self.history))
                self.register.assert_called_once_with(self.readline.write_history_file, str(self.history))

    def test_editline_propagates_permission_errors(self):
        self.readline.backend = "editline"
        self.readline.read_history_file.side_effect = PermissionError(errno.EACCES, "Denied")

        with self.assertRaises(PermissionError):
            runpy.run_path(str(STARTUP))

        self.register.assert_not_called()

    def test_pdb_does_not_read_empty_history(self):
        history = self.history.parent / "python/pdb_history"
        history.parent.mkdir()
        history.touch()
        commands = [line[1:] for line in PDBRC.read_text().splitlines() if line.startswith("!")]

        exec("\n".join(commands), {})

        self.readline.read_history_file.assert_not_called()
        self.register.assert_called_once_with(self.readline.write_history_file, str(history))
        self.assertEqual(history.read_bytes(), b"")
