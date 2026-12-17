"""Strict reader for JMS portable test archives. Never applies tar ownership or links."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import stat
import tarfile


MAX_SIZE = 300 * 1024 * 1024
MAX_UNPACKED = 1024 * 1024 * 1024
MAX_ENTRIES = 8192
STAMP = "JMS_STEAMDECK_TEST.json"
SUMS = "SHA256SUMS.txt"
SUPPORT = {
    "Launch-JMS-SteamDeck.sh", "jms_steamdeck_runtime.py", "jms_steamdeck_extract.py",
    "README-STEAMDECK-TEST.md", "STEAMDECK_TEST_NOTICES.txt", "LICENSE",
    "notices/PROVIDED-NATIVE-NOTICES.txt", STAMP, SUMS,
}


def _validate(target, files, version, code, prefix):
    for name in (SUMS, STAMP):
        if name not in files or files[name][0] > 4 * 1024 * 1024:
            raise ValueError("Missing or oversized Deck manifest")
    seen = {SUMS}
    for line in (target / SUMS).read_text("utf-8").splitlines():
        digest, name = line.split("  ", 1)
        if name in seen or name not in files or files[name][1] != digest:
            raise ValueError("Bad Deck checksum")
        seen.add(name)
    if seen != files.keys() or not SUPPORT.issubset(seen):
        raise ValueError("Incomplete checksums or missing runtime")
    meta = json.loads((target / STAMP).read_text("utf-8"))
    required = dict(schemaVersion=1, applicationId="com.jim608.jms",
                    distribution="steamdeck-test-portable", platform="linux-x64",
                    versionName=version, versionCode=code, updateProtocol=1,
                    updateFeedIncluded=True, releaseAotLayoutChecked=True)
    if any(type(meta.get(k)) is not type(v) or meta[k] != v for k, v in required.items()):
        raise ValueError("Incorrect Deck package or update protocol")
    if (not re.fullmatch("[a-f0-9]{40}", meta["baseSourceCommit"]) or
            not re.fullmatch(prefix + "[a-f0-9]{52}", meta["sourceFingerprint"])):
        raise ValueError("Package source identity changed")
    records = meta["bundleFiles"]
    encoded = json.dumps(records, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    if hashlib.sha256(encoded).hexdigest() != meta["bundleFingerprint"]:
        raise ValueError("Bundle manifest changed")
    bundle = set()
    for item in records:
        name = item["path"]
        if name in bundle or files.get(name) != (item["size"], item["sha256"]):
            raise ValueError("Bundle file differs from manifest")
        bundle.add(name)
    if (not {"jms", "lib/libapp.so", "lib/libflutter_linux_gtk.so", "data/icudtl.dat"} <= bundle or
            not any(name.startswith("data/flutter_assets/") for name in bundle) or
            seen != bundle | SUPPORT):
        raise ValueError("Invalid portable payload")
    for name in ("jms", "lib/libapp.so", "lib/libflutter_linux_gtk.so"):
        with (target / name).open("rb") as binary:
            head = binary.read(20)
            if head[:7] != b"\x7fELF\x02\x01\x01" or head[18:] != b"\x3e\x00":
                raise ValueError("Not a Linux x64 binary")


def _unpack(source, target, root):
    paths = set()
    files = {}
    remaining = MAX_UNPACKED
    with tarfile.open(fileobj=source, mode="r|gz") as archive:
        for member in archive:
            path = member.name
            parts = path.split("/")
            if (len(paths) >= MAX_ENTRIES or len(parts) > 64 or len(path) > 2048 or
                    parts[0] != root or path.casefold() in paths or
                    any(part in ("", ".", "..") or part.casefold() == ".jms-steamdeck-test" or
                        "\\" in part or ":" in part or any(ord(c) < 32 or ord(c) == 127 for c in part)
                        for part in parts) or member.linkname or member.sparse is not None):
                raise ValueError("Invalid Deck archive member")
            paths.add(path.casefold())
            if member.isdir() and member.size == 0:
                continue
            if (len(parts) < 2 or member.type not in (tarfile.REGTYPE, tarfile.AREGTYPE)
                    or not 0 <= member.size <= remaining):
                raise ValueError("Unexpected Deck archive entry")
            remaining -= member.size
            name = "/".join(parts[1:])
            dst = target.joinpath(*parts[1:])
            dst.parent.mkdir(parents=True, exist_ok=True)
            digest = hashlib.sha256()
            with archive.extractfile(member) as content, dst.open("xb") as output:
                for block in iter(lambda: content.read(256 * 1024), b""):
                    digest.update(block)
                    output.write(block)
            if dst.stat().st_size != member.size:
                raise ValueError("Incomplete archive member")
            if name in ("jms", "Launch-JMS-SteamDeck.sh"):
                dst.chmod(0o700)
            files[name] = member.size, digest.hexdigest()
    return files


def extract_update(archive: Path, target: Path, digest: str, size: int,
                   version: str, code: int, prefix: str):
    """Verify before extracting into a new, private directory owned by the launcher."""
    if (not 0 < size <= MAX_SIZE or not re.fullmatch("[a-f0-9]{12}", prefix) or
            not re.fullmatch(r"\d+\.\d+\.\d+-jms\.\d+", version) or code < 1 or
            not stat.S_ISREG(archive.lstat().st_mode) or archive.stat().st_size != size):
        raise ValueError("Invalid Deck asset")
    root = f"JMS-SteamDeck-TEST-{version}+{code}-linux-x64-{prefix}"
    with archive.open("rb") as src:
        checksum = hashlib.sha256()
        for block in iter(lambda: src.read(1024 * 1024), b""):
            checksum.update(block)
        if checksum.hexdigest() != digest:
            raise ValueError("Archive checksum mismatch")
        src.seek(0)
        target.mkdir(mode=0o700)
        try:
            _validate(target, _unpack(src, target, root), version, code, prefix)
        except BaseException:
            shutil.rmtree(target)
            raise
