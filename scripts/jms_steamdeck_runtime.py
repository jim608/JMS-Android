"""Stable Steam Deck TEST launcher. Only the child executable changes slots.

The state file is the commit point. Until an update reaches its first frame
and stays up, "active" is still the last working version. A trial left on
disk (power loss, SIGKILL) is recovered before any child may use the profile.
"""

from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time


PROFILE = {"config": "XDG_CONFIG_HOME", "data": "XDG_DATA_HOME",
           "cache": "XDG_CACHE_HOME", "tmp": "TMPDIR"}
SNAPSHOT = ("config", "data")
START_TIMEOUT = 60
START_GRACE = 5
RESTART = 42
BASE = "base"
DIGEST = re.compile("[a-f0-9]{64}")
VERSION = re.compile(r"(\d+)\.(\d+)\.(\d+)-jms\.(\d+)")


def directory(path):
    if path.is_symlink():
        raise ValueError("Linked update or profile directory")
    path.mkdir(mode=0o700, exist_ok=True)
    return path


def regular(path):
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError("Expected a regular, unlinked file")
    return path


@contextmanager
def lock(path):
    import fcntl
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield fd
    finally:
        # Close instead of LOCK_UN. If a supervisor dies, its child still
        # owns the instance lock until it exits.
        os.close(fd)


def sync_directory(path):
    if os.name == "posix":
        fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


def sync_tree(path):
    def fail(exc):
        raise exc
    for parent, dirs, files in os.walk(path, topdown=False, onerror=fail):
        parent = Path(parent)
        if any((parent / name).is_symlink() for name in dirs):
            raise ValueError("Linked directory in update or profile")
        for name in files:
            with regular(parent / name).open("rb") as stream:
                os.fsync(stream.fileno())
        sync_directory(parent)


def copy_profile_file(source, target):
    # Try a copy-on-write snapshot on supporting Linux filesystems. Never
    # hard-link profile data: an in-place migration must not alter the backup.
    size = regular(Path(source)).stat().st_size
    if sys.platform.startswith("linux"):
        import fcntl
        try:
            with open(source, "rb") as src, open(target, "xb") as dst:
                fcntl.ioctl(dst, 0x40049409, src.fileno())  # FICLONE
        except OSError:
            pass
        else:
            return shutil.copystat(source, target)
    if shutil.disk_usage(Path(target).parent).free < size + 32 * 1024 * 1024:
        raise OSError("Insufficient space for profile rollback")
    return shutil.copy2(source, target)


def identity(folder):
    meta = json.loads(regular(folder / "JMS_STEAMDECK_TEST.json").read_text("utf-8"))
    version, code = meta["versionName"], meta["versionCode"]
    if (meta["applicationId"] != "com.jim608.jms" or meta["platform"] != "linux-x64" or
            meta["distribution"] != "steamdeck-test-portable" or
            type(code) is not int or code < 1 or not VERSION.fullmatch(version)):
        raise ValueError("Wrong Steam Deck release identity")
    return version, code


def digest(path):
    with regular(path).open("rb") as stream:
        sha = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(block)
        return sha.hexdigest()


def check_slot(folder, slot):
    """Recheck staged bytes after an arbitrary delay before restart."""
    manifest = folder / "SHA256SUMS.txt"
    if slot != BASE and digest(manifest) != slot:
        raise ValueError("Staged manifest changed")
    expected = {"SHA256SUMS.txt": None}
    for line in regular(manifest).read_text("utf-8").splitlines():
        checksum, name = line.split("  ", 1)
        if (not name or name.startswith("/") or ".." in Path(name).parts or
                name in expected or not DIGEST.fullmatch(checksum)):
            raise ValueError("Invalid staged checksum")
        expected[name] = checksum
    files = set()
    for parent, dirs, names in os.walk(folder):
        parent = Path(parent)
        if slot == BASE and parent == folder and ".jms-steamdeck-test" in dirs:
            dirs.remove(".jms-steamdeck-test")
        if any((parent / name).is_symlink() for name in dirs):
            raise ValueError("Linked directory in staged release")
        files.update((parent / name).relative_to(folder).as_posix() for name in names)
    if not {"jms", "JMS_STEAMDECK_TEST.json"} <= files or files != expected.keys():
        raise ValueError("Staged release files changed")
    for name, checksum in expected.items():
        if checksum and digest(folder / name) != checksum:
            raise ValueError("Staged release changed")


class Runtime:
    def __init__(self, root):
        self.root = root
        self.profile = directory(root / ".jms-steamdeck-test")
        self.updates = directory(self.profile / "updates")
        self.journal = self.updates / "state.json"
        self.transaction = self.updates / "transaction.lock"
        self.backup = self.updates / "snapshot"
        self.incoming = self.updates / "incoming"

    def folder(self, slot):
        if slot == BASE:
            return self.root
        if not DIGEST.fullmatch(slot):
            raise ValueError("Invalid application slot")
        path = self.updates / ("slot-" + slot)
        if path.is_symlink():
            raise ValueError("Linked application slot")
        return path

    def read(self):
        if not self.journal.exists():
            return dict(active=BASE, previous=None, pending=None, trial=False)
        state = json.loads(regular(self.journal).read_text("utf-8"))
        self.folder(state["active"])
        for key in ("pending", "previous"):
            if state[key] is not None:
                self.folder(state[key])
                if state[key] == state["active"]:
                    raise ValueError("Repeated active slot")
        if type(state["trial"]) is not bool or (state["trial"] and state["pending"] is None):
            raise ValueError("Invalid update journal")
        return state

    def save(self, state):
        out = tempfile.NamedTemporaryFile("w", dir=self.updates, delete=False)
        try:
            with out:
                json.dump(state, out)
                out.flush()
                os.fsync(out.fileno())
            os.replace(out.name, self.journal)
            sync_directory(self.updates)
        finally:
            Path(out.name).unlink(missing_ok=True)

    def collect(self, state):
        # Only slot directories created by this supervisor can be retired.
        keep = {state[key] for key in ("active", "previous", "pending")}
        for path in self.updates.glob("slot-*"):
            slot = path.name[5:]
            if DIGEST.fullmatch(slot) and slot not in keep:
                shutil.rmtree(path)
        if self.incoming.exists():
            shutil.rmtree(self.incoming)
        if not state["trial"] and self.backup.exists():
            shutil.rmtree(self.backup)

    def stage(self, archive, sha256, size, version, code, prefix):
        from jms_steamdeck_extract import extract_update
        with lock(self.transaction):
            state = self.read()
            if state["pending"] is not None:
                raise ValueError("A Deck update is already pending")
            current, build = identity(self.folder(state["active"]))
            if (not VERSION.fullmatch(version) or code <= build or
                    tuple(map(int, VERSION.fullmatch(version).groups())) <=
                    tuple(map(int, VERSION.fullmatch(current).groups()))):
                raise ValueError("Expected a newer Steam Deck build")
            self.collect(state)
            try:
                extract_update(archive, self.incoming, sha256, size, version, code, prefix)
                if identity(self.incoming) != (version, code):
                    raise ValueError("Wrong staged version")
                slot = digest(self.incoming / "SHA256SUMS.txt")
                sync_tree(self.incoming)
                self.incoming.rename(self.folder(slot))
                sync_directory(self.updates)
                self.save(dict(state, pending=slot))
            finally:
                if self.incoming.exists():
                    shutil.rmtree(self.incoming)

    def rollback(self):
        with lock(self.transaction):
            state = self.read()
            if state["pending"] is not None or state["previous"] is None:
                raise ValueError("No available rollback")
            self.save(dict(state, pending=state["previous"]))

    def restore(self, state):
        # Moving each saved directory is idempotent. A missing source means
        # that restore already finished that directory before interruption.
        if not self.backup.is_dir() or self.backup.is_symlink():
            raise ValueError("Missing rollback snapshot")
        for name in SNAPSHOT:
            source, live = self.backup / name, self.profile / name
            if source.is_symlink() or live.is_symlink():
                raise ValueError("Linked profile")
            if source.exists():
                if live.exists():
                    live.rename(self.backup / ("failed-" + name))
                source.rename(live)
                sync_directory(self.profile)
                sync_directory(self.backup)
            elif not live.is_dir():
                raise ValueError("Incomplete rollback snapshot")
        restored = dict(state, trial=False, pending=None)
        self.save(restored)
        return restored

    def start(self, slot, args, instance, *, rollback=False, notice=False, ready=None):
        folder = self.folder(slot)
        version, code = identity(folder)
        env = dict(os.environ, JMS_DECK_ROOT=str(self.root),
                   JMS_DECK_VERSION=version, JMS_DECK_BUILD=str(code),
                   JMS_DECK_CAN_ROLLBACK="1" if rollback else "0",
                   JMS_DECK_NOTICE="rolledBack" if notice else "",
                   JMS_DECK_READY=str(ready) if ready else "")
        env.update({variable: str(self.profile / name) for name, variable in PROFILE.items()})
        argv = [str(regular(folder / "jms")), "--handheld", "--skipNotifications", *args]
        return subprocess.Popen(argv, cwd=folder, env=env, pass_fds=(instance,))

    def trial(self, state, args, instance):
        slot = state["pending"]
        ready = self.profile / "tmp" / ("ready-" + secrets.token_hex(16))
        child = None
        try:
            check_slot(self.folder(slot), slot)
            self.backup.mkdir(mode=0o700)
            for name in SNAPSHOT:
                shutil.copytree(self.profile / name, self.backup / name, symlinks=True,
                                copy_function=copy_profile_file)
            sync_tree(self.backup)
            self.save(dict(state, trial=True))
            manual = slot == state["previous"]
            child = self.start(slot, args, instance, rollback=not manual, ready=ready)
            if not healthy(child, ready):
                raise ValueError("Updated JMS did not start")
        except (OSError, ValueError, KeyError, TypeError):
            stop(child)
            if self.read()["trial"]:
                self.restore(state)
            else:
                # No trial wrote to the profile, e.g. insufficient disk space.
                if self.backup.exists():
                    shutil.rmtree(self.backup)
                self.save(dict(state, pending=None))
            return None
        except BaseException:
            stop(child)
            raise
        finally:
            if ready.is_file():
                ready.unlink(missing_ok=True)
        # A failed commit must not leave a candidate running unsupervised.
        try:
            self.save(dict(active=slot, previous=None if manual else state["active"],
                           pending=None, trial=False))
        except BaseException:
            stop(child)
            raise
        return child

    def launch(self, args):
        with lock(self.updates / "instance.lock") as instance:
            restart = False
            while True:
                with lock(self.transaction):
                    state = self.read()
                    if restart and state["pending"] is None:
                        return 0
                    rolled_back = state["trial"]
                    if rolled_back:
                        state = self.restore(state)
                    for name in PROFILE:
                        directory(self.profile / name)
                    self.collect(state)
                    child = None
                    if state["pending"]:
                        child = self.trial(state, args, instance)
                        rolled_back = child is None
                        state = self.read()
                        self.collect(state)
                    if child is None:
                        child = self.start(state["active"], args, instance,
                                           rollback=bool(state["previous"]), notice=rolled_back)
                try:
                    code = child.wait()
                finally:
                    stop(child)
                if code == 127:
                    report_missing_libraries(self.folder(state["active"]))
                if code != RESTART:
                    return code
                restart = True


def report_missing_libraries(folder):
    """On loader failure, name missing dependencies even when launched by Steam."""
    try:
        result = subprocess.run(
            ["/usr/bin/ldd", str(regular(folder / "jms"))], cwd=folder,
            env=dict(os.environ, LC_ALL="C"), capture_output=True, timeout=5,
            text=True, errors="replace",
        )
        names = sorted(set(re.findall(
            r"^\s*([A-Za-z0-9_.+-]+\.so(?:\.[A-Za-z0-9_.+-]+)?) => not found\s*$",
            result.stdout, re.MULTILINE)))
        if not names:
            return
        libraries = ", ".join(names[:12])
        locale = os.getenv("LC_ALL") or os.getenv("LC_MESSAGES") or os.getenv("LANG", "")
        if locale.startswith("zh"):
            message = (f"JMS 無法啟動，系統缺少 {libraries}。\n"
                       "請先使用原本能運作的版本，或在桌面模式查看 JMS-Linux 的 Flatpak 安裝說明。"
                       "請勿從其他系統單獨複製函式庫。")
        else:
            message = (f"JMS could not start. Missing libraries: {libraries}.\n"
                       "Keep using the last working version or see the JMS-Linux Flatpak "
                       "instructions in Desktop Mode. Avoid copying individual libraries.")
        print(message, file=sys.stderr)
        for tool, option in (("kdialog", "--error"), ("zenity", "--error")):
            program = shutil.which(tool)
            if program:
                args = [message] if tool == "kdialog" else ["--text", message]
                if subprocess.run([program, option, *args], timeout=90).returncode == 0:
                    break
    except (OSError, ValueError, subprocess.TimeoutExpired):
        # The application exit status remains authoritative without desktop tools.
        pass


def healthy(child, marker):
    deadline = time.monotonic() + START_TIMEOUT
    observed = None
    while time.monotonic() < deadline:
        status = child.poll()
        if observed is None and marker.exists():
            with regular(marker).open("rb") as signal_file:
                if signal_file.read(7) == b"ready\n":
                    observed = time.monotonic()
        if status is not None:
            return observed is not None and status in (0, RESTART)
        if observed is not None and time.monotonic() - observed >= START_GRACE:
            return True
        time.sleep(0.1)
    return False


def stop(child):
    if child is not None and child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def main(args):
    os.umask(0o077)
    root = Path(__file__).resolve().parent
    sys.path.insert(0, str(root))  # -I intentionally excludes the working directory
    app = Runtime(root)
    if args[:1] == ["launch"]:
        def terminate(signum, frame):
            raise SystemExit(128 + signum)
        signal.signal(signal.SIGTERM, terminate)
        return app.launch(args[1:])
    if args[:1] == ["stage"] and len(args) == 7:
        _, path, sha256, size, version, code, prefix = args
        app.stage(Path(path), sha256, int(size), version, int(code), prefix)
    elif args == ["rollback"]:
        app.rollback()
    else:
        raise ValueError("Unknown Steam Deck launcher command")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, KeyError, TypeError, shutil.Error, ImportError):
        sys.exit("JMS Steam Deck operation failed")
