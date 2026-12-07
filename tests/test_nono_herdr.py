import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from importlib.machinery import SourceFileLoader
from pathlib import Path
from unittest.mock import Mock, call, patch

SCRIPT = Path(__file__).resolve().parents[1] / "bin/nono-herdr"
LOADER = SourceFileLoader("nono_herdr", str(SCRIPT))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
assert SPEC is not None
nono_herdr = importlib.util.module_from_spec(SPEC)
with patch.object(sys, "path", [str(SCRIPT.parent), *sys.path]):
    LOADER.exec_module(nono_herdr)


class LauncherTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.enterContext(patch.dict(os.environ, {"XDG_STATE_HOME": str(self.root)}, clear=True))
        self.sandbox = nono_herdr.Sandbox()
        self.target = self.root / 'project "with spaces"'
        self.target.mkdir()
        self.machine = nono_herdr.machine_name(self.target)
        self.core = Mock()
        self.core.transport.return_value = "/bin/sh -c 'exec /usr/bin/nc -U \"$1\"' nono-herdr /tmp/private/core.sock"
        self.enterContext(patch.object(self.sandbox, "core", return_value=self.core))
        self.enterContext(patch.object(nono_herdr.os, "chdir"))

    def mark_sandbox(self, target=None):
        target = self.target if target is None else target
        marker = self.sandbox.marker(target)
        marker.parent.mkdir(parents=True)
        marker.write_text(f"{target}\n")

    def make_workspace(self, name="EDI-244"):
        workspace = self.sandbox.workspaces_dir / name
        repo = self.root / "bitfreighter/.jj/repo"
        repo.mkdir(parents=True, exist_ok=True)
        (workspace / ".jj").mkdir(parents=True)
        (workspace / ".jj/repo").write_text(f"{repo}\n")
        return workspace

    def test_open_registers_permanent_machine_and_creates_explicit_space(self):
        self.core.running.return_value = False
        with (
            patch.object(self.sandbox, "host", side_effect=['{"machines": []}', ""]) as host,
            patch.object(self.sandbox, "desktop", return_value={"spaces": []}) as desktop,
            patch.object(nono_herdr, "metadata_grants", return_value=["--allow", "/jj metadata"]),
        ):
            self.sandbox.open(self.target, "open", None, ["--read", "/extra"])
        self.core.start.assert_called_once_with(
            ["--read", "/extra", "--allow", "/jj metadata"], {"XDG_STATE_HOME": str(self.root)}
        )
        self.assertEqual(
            host.call_args_list,
            [
                call("machine", "ls", "--json"),
                call("machine", "add", "--name", self.machine, "--via", self.core.transport.return_value),
            ],
        )
        command, method, payload = desktop.call_args.args
        self.assertEqual((command, method), ("do", "space.new"))
        self.assertEqual(
            json.loads(payload),
            {
                "folder": str(self.target),
                "machine": self.machine,
                "name": self.target.name,
            },
        )
        self.assertTrue(self.sandbox.managed(self.target))

    def test_workspace_machine_and_space_have_distinct_names(self):
        for argument, folder in (("EDI-244", "EDI-244"), (None, "bitfreighter.random")):
            with self.subTest(argument=argument):
                workspace = self.make_workspace(folder)
                machine = "edi-244" if argument else nono_herdr.machine_name(workspace)
                self.core.running.return_value = False
                with (
                    patch.object(nono_herdr, "existing_workspace", return_value=None),
                    patch.object(nono_herdr, "create_workspace", return_value=workspace) as create,
                    patch.object(nono_herdr, "metadata_grants", return_value=[]),
                    patch.object(self.sandbox, "host", side_effect=['{"machines": []}', ""]) as host,
                    patch.object(self.sandbox, "desktop", return_value={"spaces": []}) as desktop,
                ):
                    self.sandbox.open(self.target, "workspace", argument, [])
                create.assert_called_once_with(self.sandbox.workspaces_dir, argument)
                self.assertEqual(
                    host.call_args_list,
                    [
                        call("machine", "ls", "--json"),
                        call("machine", "add", "--name", machine, "--via", self.core.transport.return_value),
                    ],
                )
                command, method, payload = desktop.call_args.args
                self.assertEqual((command, method), ("do", "space.new"))
                self.assertEqual(
                    json.loads(payload), {"machine": machine, "folder": str(workspace), "name": "bitfreighter"}
                )
                self.assertTrue(self.sandbox.managed(workspace))

    def test_named_workspace_renames_legacy_registration_and_space_in_place(self):
        workspace = self.make_workspace()
        self.mark_sandbox(workspace)
        self.core.running.return_value = True
        legacy = nono_herdr.machine_name(workspace)
        transport = self.core.transport.return_value
        machines = {
            "machines": [
                {"name": "not-via", "target": transport, "via": False},
                {"name": "other-via", "target": f"{transport}.other", "via": True},
                {"name": legacy, "target": transport, "via": True},
            ]
        }
        spaces = {"spaces": [{"id": "existing", "machine": "edi-244", "folder": str(workspace), "name": "EDI-244"}]}
        with (
            patch.object(nono_herdr, "existing_workspace", return_value=workspace),
            patch.object(self.sandbox, "host", side_effect=[json.dumps(machines), ""]) as host,
            patch.object(self.sandbox, "desktop", side_effect=[{"spaces": []}, spaces, {}, {}]) as desktop,
        ):
            self.sandbox.open(self.target, "workspace", "EDI-244", [])
        self.assertEqual(
            host.call_args_list,
            [call("machine", "ls", "--json"), call("machine", "rename", legacy, "edi-244")],
        )
        self.core.start.assert_not_called()
        self.core.stop.assert_not_called()
        self.assertEqual(
            desktop.call_args_list,
            [
                call("ls"),
                call("ls"),
                call("do", "space.rename", '{"id": "existing", "name": "bitfreighter"}'),
                call("do", "space.select", '{"id": "existing"}'),
            ],
        )

    def test_named_workspace_does_not_replace_foreign_registration(self):
        workspace = self.make_workspace()
        self.mark_sandbox(workspace)
        self.core.running.return_value = True
        machines = {
            "machines": [
                {"name": nono_herdr.machine_name(workspace), "target": self.core.transport.return_value, "via": True},
                {"name": "edi-244", "target": "unrelated", "via": True},
            ]
        }
        with (
            patch.object(nono_herdr, "existing_workspace", return_value=workspace),
            patch.object(self.sandbox, "host", return_value=json.dumps(machines)) as host,
            patch.object(self.sandbox, "desktop", return_value={"spaces": []}) as desktop,
            self.assertRaisesRegex(ValueError, "edi-244"),
        ):
            self.sandbox.open(self.target, "workspace", "EDI-244", [])
        host.assert_called_once_with("machine", "ls", "--json")
        desktop.assert_called_once_with("ls")
        self.core.start.assert_not_called()
        self.core.stop.assert_not_called()

    def test_direct_workspace_open_reuses_readable_machine_and_existing_space(self):
        workspace = self.make_workspace()
        self.mark_sandbox(workspace)
        self.core.running.return_value = True
        machines = {"machines": [{"name": "edi-244", "target": self.core.transport.return_value, "via": True}]}
        spaces = {"spaces": [{"id": "existing", "machine": "edi-244", "folder": str(workspace), "name": "EDI-244"}]}
        with (
            patch.object(self.sandbox, "host", return_value=json.dumps(machines)) as host,
            patch.object(self.sandbox, "desktop", return_value=spaces) as desktop,
        ):
            self.sandbox.open(workspace, "open", None, [])
        host.assert_called_once_with("machine", "ls", "--json")
        self.core.start.assert_not_called()
        self.assertEqual(
            desktop.call_args_list,
            [call("ls"), call("ls"), call("do", "space.select", '{"id": "existing"}')],
        )

    def test_existing_core_and_space_are_reused_by_machine_and_folder(self):
        self.mark_sandbox()
        self.core.running.return_value = True
        machines = {"machines": [{"name": self.machine, "target": self.core.transport.return_value, "via": True}]}
        spaces = {
            "spaces": [
                {"id": "wrong-machine", "machine": "local", "folder": str(self.target)},
                {"id": "wrong-folder", "machine": self.machine, "folder": "/elsewhere"},
                {"id": "matching", "machine": self.machine, "folder": str(self.target)},
            ]
        }
        with (
            patch.object(self.sandbox, "host", return_value=json.dumps(machines)) as host,
            patch.object(self.sandbox, "desktop", return_value=spaces) as desktop,
        ):
            self.sandbox.open(self.target, "open", None, [])
        self.core.start.assert_not_called()
        host.assert_called_once_with("machine", "ls", "--json")
        self.assertEqual(
            desktop.call_args_list,
            [
                call("ls"),
                call("ls"),
                call("do", "space.select", '{"id": "matching"}'),
            ],
        )

    def test_wrong_transport_is_neither_reused_nor_replaced(self):
        self.mark_sandbox()
        machines = {"machines": [{"name": self.machine, "target": "unrelated", "via": True}]}
        with (
            patch.object(self.sandbox, "host", return_value=json.dumps(machines)) as host,
            patch.object(self.sandbox, "desktop", return_value={"spaces": []}) as desktop,
            self.assertRaisesRegex(ValueError, "not registered to this sandbox"),
        ):
            self.sandbox.open(self.target, "open", None, [])
        self.core.start.assert_not_called()
        host.assert_called_once_with("machine", "ls", "--json")
        desktop.assert_called_once_with("ls")

    def test_closed_desktop_prevents_creating_workspace(self):
        with (
            patch.object(self.sandbox, "spaces", side_effect=nono_herdr.DesktopError("no Herdr window")),
            patch.object(nono_herdr, "create_workspace") as create,
            self.assertRaisesRegex(nono_herdr.DesktopError, "no Herdr window"),
        ):
            self.sandbox.open(self.target, "workspace", None, [])
        create.assert_not_called()
        self.core.start.assert_not_called()

    def test_delayed_desktop_layout_is_retried_but_ambiguous_failure_is_not(self):
        missing = f"Herdr has no machine called {self.machine}. See hc machine ls; machines added with --temp stay out of Herdr."
        for stream in ("stdout", "stderr"):
            with self.subTest(stream=stream):
                success = subprocess.CompletedProcess([], 0, stdout='{"space": "new"}', stderr="")
                fields = {"stdout": "", "stderr": ""} | {stream: json.dumps({"error": missing})}
                delayed = subprocess.CompletedProcess([], 1, **fields)
                with (
                    patch.object(self.sandbox, "spaces", return_value=[]),
                    patch.object(nono_herdr, "executable", return_value="/tools/herdr-app"),
                    patch.object(nono_herdr.subprocess, "run", side_effect=[delayed, success]) as run,
                    patch.object(nono_herdr.time, "sleep") as sleep,
                ):
                    self.sandbox.open_space(self.machine, self.target, self.target.name)
                self.assertEqual(run.call_count, 2)
                sleep.assert_called_once()
        with (
            patch.object(self.sandbox, "spaces", return_value=[]),
            patch.object(self.sandbox, "desktop", side_effect=nono_herdr.DesktopError("the window hung up")) as desktop,
            self.assertRaisesRegex(nono_herdr.DesktopError, "the window hung up"),
        ):
            self.sandbox.open_space(self.machine, self.target, self.target.name)
        desktop.assert_called_once()

    def test_host_commands_address_the_invoking_core(self):
        self.sandbox.core_executable = "/tools/herdr-core"
        env = {"HC_TERMINAL_SOCKET": "/tmp/invoking.sock", "HC_SOCKET": "/tmp/other.sock"}
        with (
            patch.dict(os.environ, env),
            patch.object(nono_herdr.subprocess, "check_output", return_value='{"machines": []}') as run,
        ):
            self.assertEqual(self.sandbox.machines(), [])
        run.assert_called_once_with(
            ["/tools/herdr-core", "machine", "ls", "--json"],
            text=True,
            env={"XDG_STATE_HOME": str(self.root), **env, "HC_SOCKET": "/tmp/invoking.sock"},
        )

    def test_stop_forgets_readable_registration_and_stops_the_sandbox(self):
        workspace = self.make_workspace()
        self.mark_sandbox(workspace)
        self.core.running.return_value = True
        machines = {"machines": [{"name": "edi-244", "target": self.core.transport.return_value, "via": True}]}
        with patch.object(self.sandbox, "host", side_effect=[json.dumps(machines), ""]) as host:
            self.assertTrue(self.sandbox.stop(workspace))
        self.assertEqual(
            host.call_args_list,
            [
                call("machine", "ls", "--json"),
                call("machine", "rm", "edi-244"),
            ],
        )
        self.core.stop.assert_called_once_with()

    def test_list_reports_machine_matched_by_transport(self):
        workspace = self.make_workspace()
        self.mark_sandbox(workspace)
        self.core.running.return_value = True
        machines = {
            "machines": [
                {"name": nono_herdr.machine_name(workspace), "target": "unrelated", "via": True},
                {"name": "edi-244", "target": self.core.transport.return_value, "via": True},
            ]
        }
        with (
            patch.object(self.sandbox, "host", return_value=json.dumps(machines)),
            patch("builtins.print") as output,
        ):
            self.sandbox.list_workspaces()
        self.assertEqual(
            output.call_args_list,
            [call("ID\tSTATUS\tMACHINE\tPATH"), call(f"EDI-244\trunning\tedi-244\t{workspace}")],
        )

    def test_remove_rejects_unmanaged_or_dirty_workspace_before_stop(self):
        managed = self.sandbox.workspaces_dir / "TICKET-123"
        for workspace in (self.target, managed):
            (workspace / ".jj").mkdir(parents=True)
            (workspace / ".jj/repo").write_text("../../repo\n")
        with (
            patch.object(self.sandbox, "stop_locked") as stop,
            patch.object(nono_herdr.subprocess, "check_output", return_value="false") as status,
            patch.object(nono_herdr.subprocess, "run") as run,
        ):
            with self.assertRaisesRegex(ValueError, "Not a managed workspace"):
                self.sandbox.remove(self.target)
            status.assert_not_called()
            with self.assertRaisesRegex(ValueError, "working-copy changes or a description"):
                self.sandbox.remove(managed)
            self.assertIn('empty && description == ""', status.call_args.args[0])
        stop.assert_not_called()
        run.assert_not_called()
        self.assertTrue(managed.is_dir())


if __name__ == "__main__":
    unittest.main()
