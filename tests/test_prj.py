#!/usr/bin/env python3
import importlib.util
import json
import sys
import unittest
from importlib.machinery import SourceFileLoader
from pathlib import Path
from unittest.mock import call, patch

SCRIPT = Path(__file__).parents[1] / "bin" / "prj"
LOADER = SourceFileLoader("prj", str(SCRIPT))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
assert SPEC is not None
prj = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(prj)


class PrjTest(unittest.TestCase):
    def setUp(self):
        for name in ("is_kitty", "is_tmux", "is_tuios", "is_wayland", "is_zellij"):
            self.enterContext(patch.object(prj, name, False))

    def test_herdr_without_path_opens_the_picker(self):
        with (
            patch.object(prj.shutil, "which", return_value="/bin/herdr-app"),
            patch.object(sys, "argv", ["prj"]),
            patch.object(prj, "herdr_command") as command,
        ):
            prj.main()
        command.assert_called_once_with("mod.open", name="prj")

    def test_herdr_with_path_selects_the_space_without_a_picker(self):
        folder = str(SCRIPT.parent)
        spaces = {
            "spaces": [
                {"id": "remote", "machine": "branch", "folder": folder},
                {"id": "local", "machine": None, "folder": folder},
            ]
        }
        with (
            patch.object(prj.shutil, "which", return_value="/bin/herdr-app"),
            patch.object(sys, "argv", ["prj", str(SCRIPT.parent / ".." / "bin")]),
            patch.object(prj, "run", side_effect=["", json.dumps(spaces)]) as run,
            patch.object(prj, "herdr_command") as command,
        ):
            prj.main()
        command.assert_called_once_with("space.select", id="local")
        self.assertEqual(run.call_count, 2)

    def test_herdr_creates_a_space_on_the_requested_machine_and_splits_its_pane(self):
        folder = "/home/adam/code/my project"
        created = {"space": "branch/space", "tab": "branch/tab", "terminal": "branch/terminal"}
        spaces = {
            "spaces": [
                {
                    "id": "branch/space",
                    "tabs": [
                        {
                            "id": "branch/tab",
                            "terminals": [
                                {"terminal": "branch/terminal", "pane": "branch/pane"},
                            ],
                        }
                    ],
                }
            ]
        }
        with (
            patch.object(prj.shutil, "which", return_value="/bin/herdr-app"),
            patch.object(sys, "argv", ["prj", "--herdr-machine", "branch", folder]),
            patch.object(prj, "run", side_effect=['{"spaces":[]}', json.dumps(spaces)]) as run,
            patch.object(prj, "herdr_command", side_effect=[json.dumps(created), "", ""]) as command,
        ):
            prj.main()
        self.assertEqual(run.call_args_list, [call("herdr-app ls")] * 2)
        self.assertEqual(
            command.call_args_list,
            [
                call("space.new", machine="branch", name="my project", folder=folder),
                call("pane.split", direction="right", pane="branch/pane"),
                call("pane.focus", pane="branch/pane"),
            ],
        )

    def test_nested_backends_keep_fzf(self):
        for backend in ("is_tmux", "is_tuios", "is_zellij"):
            with (
                self.subTest(backend=backend),
                patch.object(prj, backend, True),
                patch.object(prj, "run", side_effect=["/src/project", "/src/project"]) as run,
            ):
                self.assertEqual(prj.prj_finder(), "/src/project")
                self.assertEqual(
                    run.call_args_list,
                    [call("zoxide query --list"), call(prj.FINDER, input="/src/project")],
                )

    def test_nested_tuios_opens_project(self):
        with (
            patch.object(prj, "is_tuios", True),
            patch.object(prj, "run") as run,
            patch.object(prj, "tuios_workspace", return_value=None) as workspace,
        ):
            prj.open_project("/src/project")
        workspace.assert_called_once_with("project")
        run.assert_called_once_with("zoxide add /src/project")

    def test_nested_tmux_selects_existing_window(self):
        with (
            patch.object(prj, "is_tmux", True),
            patch.object(prj, "run", side_effect=["", "1,project", ""]) as run,
        ):
            prj.open_project("/src/project")
        self.assertEqual(run.call_args, call("tmux select-window -t project"))
        self.assertEqual(run.call_args_list[0], call("zoxide add /src/project"))

    def test_nested_zellij_selects_existing_tab(self):
        with (
            patch.object(prj, "is_zellij", True),
            patch.object(prj, "run", side_effect=["", "project", ""]) as run,
        ):
            prj.open_project("/src/project")
        self.assertEqual(run.call_args, call("zellij action go-to-tab-name project"))
        self.assertEqual(run.call_args_list[0], call("zoxide add /src/project"))


if __name__ == "__main__":
    unittest.main()
