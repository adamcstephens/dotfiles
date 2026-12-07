import importlib.util
import shlex
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

SCRIPT = Path(__file__).parents[1] / "bin" / "nono_herdr_runtime.py"
SPEC = importlib.util.spec_from_file_location("nono_herdr_runtime", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
runtime = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runtime)


class CoreTest(unittest.TestCase):
    def setUp(self):
        base = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.socket_root = base / "short"
        self.socket_root.mkdir()
        self.enterContext(patch.object(runtime, "_SOCKET_ROOT", self.socket_root))
        self.root = base / "state"
        self.cwd = base / "workspace"
        self.executable = "/Applications/Herdr Core.app/Contents/MacOS/herdr-core"
        self.core = runtime.Core(self.root, self.cwd, "personal", self.executable)

    def start(self):
        with (
            patch.object(runtime.subprocess, "Popen", return_value=Mock(poll=Mock(return_value=None))) as spawn,
            patch.object(runtime, "_listening", side_effect=lambda path: path.parent.exists()),
        ):
            self.core.start(
                ["--read", "/metadata"], {"AWS_ACCESS_KEY_ID": "key", "HC_TERMINAL_ID": "t4", "HC_SCOPE": "old"}
            )
        return spawn.call_args

    def test_launch_runs_only_direct_serve_with_isolated_state(self):
        spawn = self.start()
        (directory,) = self.socket_root.iterdir()
        socket = directory / "core.sock"
        self.assertEqual(
            spawn.args[0],
            [
                "nono",
                "run",
                "--silent",
                "--profile",
                "personal",
                "--allow-cwd",
                "--read",
                "/metadata",
                "--allow",
                str(self.root / "data"),
                "--allow",
                str(directory),
                "--allow-unix-socket-dir-bind",
                str(directory),
                "--",
                "/usr/bin/env",
                "HC_SESSION=default",
                f"HC_SOCKET={socket}",
                f"XDG_STATE_HOME={self.root / 'data'}",
                "SSH_CONNECTION=127.0.0.1 0 127.0.0.1 0",
                "HC_RUNTIME=1",
                self.executable,
                "serve",
            ],
        )
        self.assertEqual(spawn.kwargs["cwd"], self.cwd)
        self.assertEqual(spawn.kwargs["env"], {"AWS_ACCESS_KEY_ID": "key"})
        self.assertTrue(spawn.kwargs["start_new_session"])
        self.assertEqual(spawn.kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(spawn.kwargs["stderr"], subprocess.STDOUT)

    def test_transport_is_fixed_and_survives_a_crash(self):
        self.start()
        (directory,) = self.socket_root.iterdir()
        transport = self.core.transport()
        self.assertEqual(
            shlex.split(transport),
            ["/bin/sh", "-c", 'exec /usr/bin/nc -U "$1"', "nono-herdr", str(directory / "core.sock")],
        )
        # Simulate a stopped listener followed by the next direct launch becoming ready.
        with (
            patch.object(runtime.subprocess, "Popen", return_value=Mock(poll=Mock(return_value=None))),
            patch.object(runtime, "_listening", side_effect=[False, True]),
        ):
            self.core.start([], {})
        self.assertEqual(self.core.transport(), transport)
        self.assertEqual(list(self.socket_root.iterdir()), [directory])

    def test_stop_kills_only_local_terminals_before_shutdown_and_waits_for_holder(self):
        self.start()
        (directory,) = self.socket_root.iterdir()
        endpoint = directory / "core.sock"
        (self.root / "cwd").write_text(str(self.cwd))

        def rpc(path, method, params):
            self.assertTrue(directory.is_dir())
            if method == "terminal.list":
                return {"terminals": [{"address": "t1"}, {"address": "other/t1"}, {"address": "t2"}]}
            if method == "server.stop":
                return {"stopped": True}
            return {"address": params["terminal"]}

        with (
            patch.object(runtime, "_rpc", side_effect=rpc) as request,
            patch.object(runtime, "_listening", return_value=True),
            patch.object(self.core, "_has_listeners", side_effect=[True, False]) as listeners,
            patch.object(runtime.time, "sleep") as sleep,
        ):
            self.core.stop()
        self.assertEqual(
            request.call_args_list,
            [
                call(endpoint, "terminal.list", {}),
                call(endpoint, "terminal.kill", {"terminal": "t1"}),
                call(endpoint, "terminal.kill", {"terminal": "t2"}),
                call(endpoint, "server.stop", {}),
            ],
        )
        self.assertEqual(listeners.call_args_list, [call(directory), call(directory)])
        sleep.assert_called_once()
        self.assertFalse(directory.exists())
        self.assertTrue((self.root / "data").is_dir())
        self.assertEqual((self.root / "cwd").read_text(), str(self.cwd))

    def test_failed_start_removes_only_new_runtime_directory(self):
        with (
            patch.object(runtime.subprocess, "Popen", return_value=Mock(poll=Mock(return_value=17))),
            patch.object(runtime, "_listening", return_value=False),
            self.assertRaisesRegex(OSError, "exited with status 17"),
        ):
            self.core.start([], {})
        self.assertEqual(list(self.socket_root.iterdir()), [])
        self.assertTrue((self.root / "data").is_dir())
        self.assertFalse(self.core.running())

    def test_rejects_a_replaced_socket_directory_without_contacting_it(self):
        self.start()
        (directory,) = self.socket_root.iterdir()
        directory.rename(self.socket_root / "original")
        directory.mkdir(mode=0o700)
        with patch.object(runtime, "_listening") as probe, self.assertRaisesRegex(ValueError, "Not the private"):
            self.core.stop()
        probe.assert_not_called()
        self.assertTrue(directory.is_dir())


if __name__ == "__main__":
    unittest.main()
