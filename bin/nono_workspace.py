import argparse
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path


def parse_args(args: list[str], workspaces_dir: Path, *, mux: str = "rex") -> tuple[str, str | None, Path, list[str]]:
    def workspace_name(value: str) -> str:
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", value):
            raise argparse.ArgumentTypeError(
                "Workspace names must start with a letter or digit and contain only letters, digits, dots, "
                "underscores, or hyphens"
            )
        return value

    parser = argparse.ArgumentParser(
        prog=f"nono-{mux}",
        description=f"Launch a sandboxed {mux.capitalize()} server and session in the current directory.",
        epilog=f"Pass nono run arguments after --, e.g. nono-{mux} -w TICKET-123 -- --read /extra",
        allow_abbrev=False,
    )
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument(
        "-w",
        "--workspace",
        nargs="?",
        const=True,
        type=workspace_name,
        metavar="NAME",
        help="open or create a named jj workspace; create a fresh workspace if no name is given",
    )
    modes.add_argument("-l", "--list", action="store_true", help="list workspace IDs, paths, status, and hosts")
    modes.add_argument(
        "-s",
        "--stop",
        nargs="?",
        const=True,
        metavar="ID|PATH",
        help="stop a server; default to the current directory",
    )
    modes.add_argument(
        "-r",
        "--remove",
        metavar="ID|PATH",
        help="stop and delete a managed workspace, including ignored files; refuse working-copy changes",
    )
    nono_args = []
    if "--" in args:
        separator = args.index("--")
        args, nono_args = args[:separator], args[separator + 1 :]
    options = parser.parse_args(args)
    mode = "open"
    name = None
    target = Path.cwd()
    if options.workspace is not None:
        mode = "workspace"
        name = options.workspace if isinstance(options.workspace, str) else None
    elif options.list:
        mode = "list"
    elif options.stop is not None or options.remove is not None:
        mode = "remove" if options.remove is not None else "stop"
        value = options.remove if mode == "remove" else options.stop
        if isinstance(value, str):
            target = Path(value)
            if "/" not in value and (workspaces_dir / value).is_dir():
                target = workspaces_dir / value
    if mode in ("list", "stop", "remove") and nono_args:
        parser.error(f"--{mode} does not accept additional arguments")
    return mode, name, target, nono_args


def workspace_repo(root: Path) -> Path:
    pointer = root / ".jj/repo"
    if pointer.is_file():
        pointer = pointer.parent / pointer.read_text().rstrip("\n")
    return pointer.resolve(strict=True)


def existing_workspace(workspaces_dir: Path, name: str | None) -> Path | None:
    if name is None:
        return None
    workspace = workspaces_dir / name
    if not workspace.exists():
        return None
    root = Path(subprocess.check_output(["jj", "root"], text=True).rstrip("\n"))
    if (workspace / ".jj/repo").is_file() and workspace_repo(workspace) == workspace_repo(root):
        names = subprocess.check_output(
            ["jj", "--ignore-working-copy", "workspace", "list", "--template", 'name ++ "\n"'], text=True
        ).splitlines()
        if name in names:
            return workspace.resolve()
    raise ValueError(f"Not a managed workspace of the current repository: {workspace}")


def create_workspace(workspaces_dir: Path, name: str | None) -> Path:
    root = Path(subprocess.check_output(["jj", "root"], text=True).rstrip("\n"))
    workspaces_dir.mkdir(parents=True, exist_ok=True)
    if name is not None:
        workspace = workspaces_dir / name
        workspace.mkdir()
    else:
        workspace = Path(tempfile.mkdtemp(prefix=f"{root.name}.", dir=workspaces_dir))
    subprocess.run(["jj", "workspace", "add", "--no-colocate", str(workspace)], check=True)
    return workspace.resolve()


def metadata_grants() -> list[str]:
    try:
        root_result = subprocess.run(
            ["jj", "root"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, check=False
        )
    except FileNotFoundError:
        return []
    if root_result.returncode:
        return []
    root = Path(root_result.stdout.rstrip("\n"))
    if not (root / ".jj/repo").is_file():
        return []
    grants = ["--allow", str(root), "--allow", str(workspace_repo(root))]
    git_result = subprocess.run(
        ["jj", "git", "root"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, check=False
    )
    if git_result.returncode == 0:
        grants.extend(["--allow", git_result.stdout.rstrip("\n")])
    return grants


def aws_credentials(profile: str) -> dict[str, str]:
    identity = subprocess.run(
        ["aws", "sts", "get-caller-identity", "--profile", profile],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    if identity.returncode:
        session = os.environ.get("NONO_AWS_SSO_SESSION")
        login = ["--sso-session", session] if session else ["--profile", profile]
        subprocess.run(["aws", "sso", "login", *login], check=True)

    credentials = json.loads(
        subprocess.check_output(["aws", "configure", "export-credentials", "--profile", profile, "--format", "process"])
    )
    env = {
        "AWS_ACCESS_KEY_ID": credentials["AccessKeyId"],
        "AWS_SECRET_ACCESS_KEY": credentials["SecretAccessKey"],
    }
    if "SessionToken" in credentials:
        env["AWS_SESSION_TOKEN"] = credentials["SessionToken"]
    return env
