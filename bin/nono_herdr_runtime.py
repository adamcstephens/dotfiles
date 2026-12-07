import json
import os
import shlex
import shutil
import signal
import socket
import stat
import subprocess
import tempfile
import time
from pathlib import Path

_SOCKET_ROOT = Path("/private/tmp")
_SOCKET_PREFIX = "nono-hc-"
_SOCKET_NAME = "core.sock"
_WAIT = 15


def _listening(path: Path) -> bool:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(0.25)
        try:
            connection.connect(str(path))
        except (FileNotFoundError, ConnectionRefusedError):
            return False
        return True


def _rpc(path: Path, method: str, params: dict[str, str]) -> dict:
    request = {"jsonrpc": "2.0", "id": 1, "method": method, "params": params}
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(30)
        connection.connect(str(path))
        connection.sendall(json.dumps(request).encode() + b"\n")
        with connection.makefile("rb") as reader:
            line = reader.readline()
    if not line:
        raise OSError(f"Herdr Core closed the socket during {method}")
    reply = json.loads(line)
    if not isinstance(reply, dict) or reply.get("id") != 1:
        raise OSError(f"Invalid Herdr Core reply to {method}")
    if "error" in reply:
        raise OSError(f"Herdr Core {method} failed: {reply['error']}")
    result = reply.get("result")
    if not isinstance(result, dict):
        raise OSError(f"Invalid Herdr Core result for {method}")
    return result


class MissingSocketMarker(ValueError):
    pass


class Core:
    def __init__(self, root: Path, cwd: Path, profile: str, executable: str):
        self.root = root.absolute()
        self.cwd = cwd
        self.profile = profile
        self.executable = executable
        self.marker = self.root / "socket-dir"

    def _socket_dir(self) -> Path | None:
        try:
            path, device, inode = self.marker.read_text().rstrip("\n").split("\t")
        except FileNotFoundError:
            return None
        directory = Path(path)
        if directory.parent != _SOCKET_ROOT or not directory.name.startswith(_SOCKET_PREFIX):
            raise ValueError(f"Invalid Herdr socket directory in {self.marker}: {directory}")
        try:
            info = directory.lstat()
        except FileNotFoundError:
            return directory
        if (
            not stat.S_ISDIR(info.st_mode)
            or info.st_uid != os.getuid()
            or info.st_mode & 0o077
            or (str(info.st_dev), str(info.st_ino)) != (device, inode)
        ):
            raise ValueError(f"Not the private Herdr socket directory recorded in {self.marker}: {directory}")
        return directory

    def _record_socket_dir(self, directory: Path) -> None:
        info = directory.lstat()
        temporary = self.marker.with_suffix(".tmp")
        try:
            temporary.write_text(f"{directory}\t{info.st_dev}\t{info.st_ino}\n")
            temporary.replace(self.marker)
        finally:
            temporary.unlink(missing_ok=True)

    def running(self) -> bool:
        directory = self._socket_dir()
        return directory is not None and _listening(directory / _SOCKET_NAME)

    def start(self, args: list[str], env: dict[str, str]) -> None:
        if not Path(self.executable).is_absolute():
            raise ValueError("Herdr Core executable must be an absolute path")
        if "--" in args:
            raise ValueError("nono options cannot supply a command in place of Herdr Core")
        directory = self._socket_dir()
        if directory is not None and _listening(directory / _SOCKET_NAME):
            raise ValueError(f"Sandboxed Herdr Core is already running at {directory}")
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        data = self.root / "data"
        data.mkdir(mode=0o700, exist_ok=True)
        if data.is_symlink():
            raise ValueError(f"Herdr Core state must not be a symlink: {data}")

        # Keep this path across crashes so Herdr can reconnect and Core can adopt its sandboxed holders.
        fresh = directory is None
        created = fresh or not directory.exists()
        if fresh:
            directory = Path(tempfile.mkdtemp(dir=_SOCKET_ROOT, prefix=_SOCKET_PREFIX))
        elif created:
            directory.mkdir(mode=0o700)
        endpoint = directory / _SOCKET_NAME
        log = self.root / "core.log"
        command = [
            "nono",
            "run",
            "--silent",
            "--profile",
            self.profile,
            "--allow-cwd",
            *args,
            "--allow",
            str(data),
            "--allow",
            str(directory),
            "--allow-unix-socket-dir-bind",
            str(directory),
            "--",
            "/usr/bin/env",
            "HC_SESSION=default",
            f"HC_SOCKET={endpoint}",
            f"XDG_STATE_HOME={data}",
            # Core's macOS launchd escape paths do not run for an SSH login.
            "SSH_CONNECTION=127.0.0.1 0 127.0.0.1 0",
            "HC_RUNTIME=1",
            self.executable,
            "serve",
        ]
        child_env = env.copy()
        for name in (
            "HC_TERMINAL_ID",
            "HC_TERMINAL_SOCKET",
            "HC_SCOPE",
            "OSC7577_TOKEN",
            "HC_LOGIN_CAPTURE",
            "HC_LAUNCHD_DIRECT",
            "HC_LAUNCHD_DETACH",
            "_HC_RESPONSIBLE_PID",
        ):
            child_env.pop(name, None)

        process = None
        try:
            if created:
                self._record_socket_dir(directory)
            with log.open("ab") as output:
                process = subprocess.Popen(
                    command,
                    cwd=self.cwd,
                    env=child_env,
                    start_new_session=True,
                    stdin=subprocess.DEVNULL,
                    stdout=output,
                    stderr=subprocess.STDOUT,
                )
            deadline = time.monotonic() + _WAIT
            while True:
                if (status := process.poll()) is not None:
                    raise OSError(f"Sandboxed Herdr Core exited with status {status}; see {log}")
                if _listening(endpoint) and process.poll() is None:
                    return
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"Sandboxed Herdr Core did not start; see {log}")
                time.sleep(0.05)
        except BaseException:
            if process is not None and process.poll() is None:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait(timeout=_WAIT)
            if created and not self._has_listeners(directory):
                shutil.rmtree(directory)
                if fresh:
                    self.marker.unlink(missing_ok=True)
            raise

    @staticmethod
    def _has_listeners(directory: Path) -> bool:
        return _listening(directory / _SOCKET_NAME) or any(
            _listening(holder) for holder in directory.glob("core.holder*.sock")
        )

    def stop(self) -> None:
        directory = self._socket_dir()
        if directory is None:
            return
        endpoint = directory / _SOCKET_NAME
        if not _listening(endpoint):
            if self._has_listeners(directory):
                raise OSError("Herdr Core is not ready but still has a holder; retry after Core recovers")
            return

        terminals = _rpc(endpoint, "terminal.list", {}).get("terminals")
        if not isinstance(terminals, list):
            raise OSError("Invalid terminal list from Herdr Core")
        for terminal in terminals:
            address = terminal.get("address") if isinstance(terminal, dict) else None
            if not isinstance(address, str) or not address:
                raise OSError("Herdr Core listed a terminal without an address")
            # terminal.list includes machines that this Core added; don't kill their jobs.
            if "/" not in address:
                _rpc(endpoint, "terminal.kill", {"terminal": address})
        if _rpc(endpoint, "server.stop", {}).get("stopped") is not True:
            raise OSError("Herdr Core did not acknowledge shutdown")
        deadline = time.monotonic() + _WAIT
        while self._has_listeners(directory):
            if time.monotonic() >= deadline:
                raise TimeoutError(f"Herdr Core or its holder did not shut down at {directory}")
            time.sleep(0.05)
        if self._socket_dir() != directory:
            raise ValueError(f"Herdr socket directory changed during shutdown: {directory}")
        shutil.rmtree(directory)
        self.marker.unlink()

    def transport(self) -> str:
        directory = self._socket_dir()
        if directory is None:
            raise MissingSocketMarker(f"No sandboxed Herdr Core socket recorded in {self.root}")
        # Herdr appends a remote shell line. It becomes $2 and is never executed.
        return shlex.join(["/bin/sh", "-c", 'exec /usr/bin/nc -U "$1"', "nono-herdr", str(directory / _SOCKET_NAME)])
