#!/usr/bin/env python3
import base64
import importlib.util
import io
import json
import os
import pwd
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from importlib.machinery import SourceFileLoader
from pathlib import Path
from unittest.mock import ANY, Mock, call, patch

SCRIPT = Path(__file__).parents[1] / "bin" / "mux-review"
LOADER = SourceFileLoader("mux_review", str(SCRIPT))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
assert SPEC is not None
mux_review = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(mux_review)


def state_sequence(state, message):
    encoded = base64.b64encode(message.encode()).decode()
    return f"\033]7501;state={state}:app=mux-review:msg={encoded}\033\\"


class ReviewTest(unittest.TestCase):
    def test_worker_reports_states_and_waits_only_on_failure(self):
        for backend in ("TUIOS_SESSION", "HC_TERMINAL_ID"):
            for status, expected_status in ((0, 0), (1, 1), (42, 42), (-15, 143)):
                with self.subTest(backend=backend, status=status):
                    self.check_worker(backend, status, expected_status)

    def test_worker_reports_cancellation_and_waits_for_enter(self):
        for backend in ("TUIOS_SESSION", "HC_TERMINAL_ID"):
            with self.subTest(backend=backend):
                self.check_worker(backend, KeyboardInterrupt(), 130)

    def test_worker_respects_explicit_no_shell_and_run(self):
        for args in (["--no-shell"], ["--run", "echo hello"], ["--run=echo hello"]):
            with self.subTest(args=args):
                self.check_worker("TUIOS_SESSION", 0, 0, args)

    def check_worker(self, backend, status, expected_status, args=None):
        output = io.StringIO()
        working = state_sequence("working", "Reviewing PR 123")
        if backend == "HC_TERMINAL_ID":
            working = "\033]2;Review PR 123\033\\" + working
        if isinstance(status, KeyboardInterrupt):
            result = "cancelled"
        else:
            result = "completed" if status == 0 else f"failed (exit {status})"
        failure_state = "blocked" if backend == "HC_TERMINAL_ID" else "error"
        terminal = state_sequence("done" if status == 0 else failure_state, f"Review of PR 123 {result}")
        if args is None:
            args = ["--post-result"]
            expected_args = ["--run", mux_review.review_shell_command("123", failure_state), *args]
            if status == 0:
                terminal = ""  # The shell command, not the worker, reports the build.
        else:
            expected_args = args

        def run(command, *, check):
            self.assertEqual(output.getvalue(), working)
            if isinstance(status, KeyboardInterrupt):
                raise status
            return Mock(returncode=status)

        def close():
            self.assertEqual(
                output.getvalue(),
                working + terminal + f"\nReview {result}. Press Enter to close.",
            )
            return "\n"

        with (
            patch.dict(os.environ, {backend: "session:test", "SHELL": "/build/bash"}, clear=True),
            patch.object(mux_review.sys, "platform", "linux"),
            patch.object(mux_review.subprocess, "run", side_effect=run) as process,
            patch.object(mux_review.sys, "stdin") as stdin,
            redirect_stdout(output),
        ):
            stdin.readline.side_effect = close
            self.assertEqual(mux_review.run_review("123", args), expected_status)
            if expected_status == 0:
                stdin.readline.assert_not_called()
                self.assertEqual(output.getvalue(), working + terminal)
            else:
                stdin.readline.assert_called_once_with()
        login_shell = pwd.getpwuid(os.getuid()).pw_shell
        process.assert_called_once_with(
            ["direnv", "exec", ".", "env", f"SHELL={login_shell}", "nixpkgs-review", "pr", "123", *expected_args],
            check=False,
        )

    def test_build_notification_precedes_shell_and_preserves_its_environment(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "nixpkgs").mkdir()
            for failure_state in ("blocked", "error"):
                for failed in ([], [{"name": "pkg"}]):
                    with self.subTest(failure_state=failure_state, failed=failed):
                        report = {"result": {"aarch64-darwin": {"failed": []}, "x86_64-linux": {"failed": failed}}}
                        (root / "report.json").write_text(json.dumps(report))
                        command = mux_review.review_shell_command("123", failure_state)
                        self.assertNotIn("\033", command)
                        shell = subprocess.run(
                            ["bash", "-c", command],
                            cwd=root,
                            env=os.environ | {"SHELL": "/bin/sh", "IN_NIX_SHELL": "impure"},
                            input='test -d nixpkgs && printf "shell: %s" "$IN_NIX_SHELL"\n',
                            capture_output=True,
                            text=True,
                            check=True,
                            timeout=5,
                        )
                        state = failure_state if failed else "done"
                        result = "failed" if failed else "completed"
                        self.assertEqual(
                            shell.stdout, state_sequence(state, f"Build of PR 123 {result}") + "shell: impure"
                        )

    def test_herdr_worker_title_uses_normalized_pr_without_control_characters(self):
        output = io.StringIO()
        with (
            patch.dict(os.environ, {"HC_TERMINAL_ID": "terminal:worker"}, clear=True),
            patch.object(mux_review.sys, "platform", "linux"),
            patch.object(
                mux_review.sys,
                "argv",
                ["mux-review", "--worker", "https://github.com/NixOS/nixpkgs/pull/1\0332\n3\a"],
            ),
            patch.object(mux_review.subprocess, "run", return_value=Mock(returncode=0)),
            patch.object(mux_review.sys, "stdin", io.StringIO("\n")),
            redirect_stdout(output),
        ):
            self.assertEqual(mux_review.main(), 0)
        self.assertEqual(output.getvalue().split("\033\\", 1)[0], "\033]2;Review PR 123")

    def test_worker_uses_caffeinate_on_darwin(self):
        with (
            patch.object(mux_review.sys, "platform", "darwin"),
            patch.object(mux_review.subprocess, "run", return_value=Mock(returncode=0)) as process,
            patch.object(mux_review.sys, "stdin"),
            redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(mux_review.run_review("123", []), 0)
        login_shell = pwd.getpwuid(os.getuid()).pw_shell
        process.assert_called_once_with(
            [
                "caffeinate",
                "direnv",
                "exec",
                ".",
                "env",
                f"SHELL={login_shell}",
                "nixpkgs-review",
                "pr",
                "123",
                "--run",
                ANY,
            ],
            check=False,
        )

    def test_tuios_keeps_worker_arguments_and_launcher_status(self):
        with (
            patch.dict(os.environ, {"TUIOS_SESSION": "session:test"}, clear=True),
            patch.object(mux_review.sys, "argv", ["mux-review", "https://github.com/NixOS/nixpkgs/pull/123", "--foo"]),
            patch.object(mux_review.subprocess, "run", return_value=Mock(returncode=7)) as process,
        ):
            self.assertEqual(mux_review.main(), 7)
        process.assert_called_once_with(
            [
                "tuios",
                "new-window",
                "123",
                "--cwd",
                os.getcwd(),
                "--",
                mux_review.sys.executable,
                str(SCRIPT.resolve()),
                "--worker",
                "123",
                "--post-result",
                "--foo",
            ],
            check=False,
        )

    def test_herdr_runs_in_a_new_background_tab_on_the_callers_core(self):
        cwd = "/work/nixpkgs checkout"
        launch_env = {
            "HC_TERMINAL_ID": "terminal:caller",
            "HC_TERMINAL_SOCKET": "/tmp/herdr-caller.sock",
            "HC_SOCKET": "/tmp/herdr-other.sock",
            "PATH": "/custom/bin",
        }
        forwarded = ["--foo", "two words", "--bar=value"]
        argv = ["mux-review", "https://github.com/NixOS/nixpkgs/pull/123", *forwarded]
        for name in ("herdr-core", "hc"):
            with (
                self.subTest(executable=name),
                patch.dict(os.environ, launch_env, clear=True),
                patch.object(mux_review.os, "getcwd", return_value=cwd),
                patch.object(mux_review.sys, "argv", argv),
                patch.object(mux_review.shutil, "which") as which,
                patch.object(mux_review.subprocess, "run") as process,
            ):
                executable = f"/custom/bin/{name}"
                which.side_effect = {name: executable}.get
                process.side_effect = [
                    Mock(
                        returncode=0,
                        stdout=json.dumps({"labels": {"herdr.space": "space:caller", "herdr.tab": "tab:caller"}}),
                    ),
                    Mock(returncode=7),
                ]
                self.assertEqual(mux_review.main(), 7)
                self.assertEqual(dict(os.environ), launch_env)
                lookups = [call("herdr-core")]
                if name == "hc":
                    lookups.append(call("hc"))
                self.assertEqual(which.call_args_list, lookups)
                core_env = launch_env | {"HC_SOCKET": launch_env["HC_TERMINAL_SOCKET"]}
                self.assertEqual(
                    process.call_args_list,
                    [
                        call(
                            [executable, "get", "--json", launch_env["HC_TERMINAL_ID"]],
                            check=False,
                            env=core_env,
                            stdout=subprocess.PIPE,
                            text=True,
                        ),
                        call(
                            [
                                executable,
                                "run",
                                "--bg",
                                "--rm",
                                "--no-notify",
                                "--parent",
                                launch_env["HC_TERMINAL_ID"],
                                "--label",
                                "herdr.space=space:caller",
                                "--cwd",
                                cwd,
                                "--",
                                mux_review.sys.executable,
                                str(SCRIPT.resolve()),
                                "--worker",
                                "123",
                                "--post-result",
                                *forwarded,
                            ],
                            check=False,
                            env=core_env,
                        ),
                    ],
                )

    def test_herdr_does_not_launch_without_a_space(self):
        for metadata in ({}, {"labels": {"herdr.tab": "tab:caller"}}):
            with self.subTest(metadata=metadata):
                output = self.check_herdr_get_failure(Mock(returncode=0, stdout=json.dumps(metadata)), 1)
                self.assertIn("herdr.space", output)

    def test_herdr_propagates_failed_get_without_launching(self):
        self.check_herdr_get_failure(Mock(returncode=29, stdout="not JSON"), 29)

    def check_herdr_get_failure(self, get_result, expected_status):
        output = io.StringIO()
        executable = "/custom/bin/herdr-core"
        env = {"HC_TERMINAL_ID": "terminal:caller", "HC_TERMINAL_SOCKET": "/tmp/herdr-caller.sock"}
        with (
            patch.dict(os.environ, env, clear=True),
            patch.object(mux_review.sys, "argv", ["mux-review", "123"]),
            patch.object(mux_review.shutil, "which", return_value=executable),
            patch.object(mux_review.subprocess, "run", return_value=get_result) as process,
            redirect_stderr(output),
        ):
            self.assertEqual(mux_review.main(), expected_status)
        process.assert_called_once_with(
            [executable, "get", "--json", env["HC_TERMINAL_ID"]],
            check=False,
            env=env | {"HC_SOCKET": env["HC_TERMINAL_SOCKET"]},
            stdout=subprocess.PIPE,
            text=True,
        )
        return output.getvalue()

    def test_herdr_reports_when_no_executable_is_available(self):
        output = io.StringIO()
        with (
            patch.dict(
                os.environ,
                {"HC_TERMINAL_ID": "terminal:caller", "HC_TERMINAL_SOCKET": "/tmp/herdr-caller.sock"},
                clear=True,
            ),
            patch.object(mux_review.sys, "argv", ["mux-review", "123"]),
            patch.object(mux_review.shutil, "which", return_value=None) as which,
            patch.object(mux_review.subprocess, "run") as process,
            redirect_stderr(output),
        ):
            self.assertEqual(mux_review.main(), 1)
        self.assertEqual(which.call_args_list, [call("herdr-core"), call("hc")])
        process.assert_not_called()
        self.assertIn("herdr-core", output.getvalue())
        self.assertIn("hc", output.getvalue())


if __name__ == "__main__":
    unittest.main()
