#!/usr/bin/env python3
"""Import one batch of Power Automate notifications on macOS. Python 3.9+."""
import argparse
import fcntl
import hashlib
import json
import os
import re
import secrets
import stat
import sys
import tempfile
import time
import unicodedata
from contextlib import contextmanager
from datetime import datetime
from pathlib import Path
from urllib.parse import unquote


MAX_BYTES = 2 * 1024 * 1024
READ = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
CREATE = os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW


@contextmanager
def directory(path, create=False, forbidden=None):
    """Walk directories by descriptor. Never follow a link, including in a parent."""
    fd = os.open("/", READ | os.O_DIRECTORY)
    try:
        for part in path.parts[1:]:
            if create:
                if os.path.samestat(os.fstat(fd), forbidden):
                    raise ValueError("Overlapping folders")
                try:
                    os.mkdir(part, 0o700, dir_fd=fd)
                except FileExistsError:
                    pass
            child = os.open(part, READ | os.O_DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
        if create and os.path.samestat(os.fstat(fd), forbidden):
            raise ValueError("Overlapping folders")
        yield fd
    finally:
        os.close(fd)


def payload(raw):
    """Forward only fields read by Inbox.parse. Preserve the original percent encoding."""
    obj = json.loads(raw.decode("utf-8-sig"))
    if not isinstance(obj, dict) or obj.get("type") not in ("teams", "email"):
        raise ValueError
    teams = obj["type"] == "teams"
    thread = "chatId" if teams else "threadId"
    fields = ("message",) if teams else ("subject", "body", "preview")
    allowed = ("type", thread, "sender", "direction", "time") + fields
    data = {k: obj[k] for k in allowed if obj.get(k) is not None}
    if not all(isinstance(v, str) for v in data.values()) or not data.get(thread, "").strip():
        raise ValueError
    if unquote(data.get("direction", "")).strip().lower() not in ("", "incoming", "outgoing"):
        raise ValueError
    if "time" in data:
        stamp = data["time"]
        if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)", stamp):
            raise ValueError
        # Older Python versions accept only three or six fractional digits.
        datetime.fromisoformat(re.sub(r"\.\d+", "", stamp).replace("Z", "+00:00"))
    if not any(unquote(data.get(k, "")).strip() for k in ("sender",) + fields):
        raise ValueError
    return json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()


def snapshot(info):
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or not 0 < info.st_size <= MAX_BYTES:
        raise ValueError
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def publish(folder, digest, data):
    """Publish a complete file without replacing any existing file or link."""
    temp = "." + secrets.token_hex(16)
    final = digest + ".json"
    with os.fdopen(os.open(temp, CREATE, 0o600, dir_fd=folder), "wb") as out:
        try:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
            try:
                os.link(temp, final, src_dir_fd=folder, dst_dir_fd=folder, follow_symlinks=False)
            except FileExistsError:
                # Recover if a previous run stopped after publishing but before recording.
                with os.fdopen(os.open(final, READ, dir_fd=folder), "rb") as old:
                    snapshot(os.fstat(old.fileno()))
                    if old.read(MAX_BYTES + 1) != data:
                        raise ValueError
        finally:
            os.unlink(temp, dir_fd=folder)


def transfer(source, root, pause=1.0):
    source, root = source.expanduser().absolute(), root.absolute()
    if ".." in source.parts or ".." in root.parts:
        raise ValueError
    # Check both directions before creating anything, including on case-insensitive APFS.
    a, b = (Path(unicodedata.normalize("NFD", str(p)).casefold()) for p in (source, root))
    if a == b or a in b.parents or b in a.parents:
        raise ValueError
    copied = duplicate = pending = rejected = 0
    with directory(source) as src:
        info = os.fstat(src)
        with directory(root, True, info) as base, directory(root / "alerts", True, info) as dst:
            flags = os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
            fd = os.open(".bridge-seen", flags, 0o600, dir_fd=base)
            with os.fdopen(fd, "r+b") as ledger:
                meta = os.fstat(fd)
                if not stat.S_ISREG(meta.st_mode) or meta.st_nlink != 1 or meta.st_uid != os.getuid():
                    raise ValueError
                fcntl.flock(fd, fcntl.LOCK_EX)
                seen = {line.strip() for line in ledger}
                candidates = {}
                for name in os.listdir(src):
                    if name.startswith(".") or not name.lower().endswith(".json"):
                        continue
                    try:
                        item = os.stat(name, dir_fd=src, follow_symlinks=False)
                        candidates[name] = snapshot(item)
                    except (OSError, ValueError):
                        rejected += 1
                if candidates:
                    time.sleep(pause)
                for name, before in candidates.items():
                    try:
                        with os.fdopen(os.open(name, READ, dir_fd=src), "rb") as stream:
                            raw = stream.read(MAX_BYTES + 1)
                            after = snapshot(os.fstat(stream.fileno()))
                        current = snapshot(os.stat(name, dir_fd=src, follow_symlinks=False))
                        if before != after or after != current or len(raw) != before[2]:
                            pending += 1
                            continue
                        data = payload(raw)
                    except (OSError, ValueError, RecursionError):
                        rejected += 1
                        continue
                    digest = hashlib.sha256(data).hexdigest()
                    record = digest.encode("ascii")
                    if record in seen:
                        duplicate += 1
                        continue
                    publish(dst, digest, data)
                    ledger.write(record + b"\n")
                    ledger.flush()
                    os.fsync(fd)
                    seen.add(record)
                    copied += 1
    return copied, duplicate, pending, rejected


def self_check():
    def check(ok):
        if not ok:
            raise ValueError

    with tempfile.TemporaryDirectory(dir="/private/tmp") as scratch:
        base = Path(scratch)
        src, root = base / "a", base / "b"
        src.mkdir()
        team = {"type": "teams", "chatId": "A", "message": "B", "extra": "C"}
        mail = {"type": "email", "threadId": "D", "preview": "E", "direction": "incoming",
                "time": "2000-01-01T00:00:00.0000000Z"}
        rows = [team, mail, team, {}, dict(team, chatId=""), dict(mail, time="F"),
                dict(team, message=[]), dict(team, direction="G"), dict(team, message="%20")]
        for n, row in enumerate(rows):
            (src / f"{n}.json").write_text(json.dumps(row))
        (src / "s.json").symlink_to(src / "0.json")
        (base / "link").symlink_to(src)
        for path, output in [(src, src), (src, src / "c"), (src, base),
                             (base / "link", root), (src, base / "link" / "d")]:
            try:
                transfer(path, output, 0)
            except (OSError, ValueError):
                continue
            raise ValueError
        check(not root.exists() and not (src / "c").exists() and not (src / "d").exists())
        check(transfer(src, root, 0) == (2, 1, 0, 7))
        files = list((root / "alerts").iterdir())
        check(len(files) == 2 and all(re.fullmatch(r"[0-9a-f]{64}\.json", p.name) for p in files))
        for p in files:
            check("extra" not in json.loads(p.read_bytes()) and p.stat().st_mode & 0o077 == 0)
            p.unlink()  # Simulate the app consuming a staged synthetic alert.
        check(transfer(src, root, 0) == (0, 3, 0, 7))
        check(all(json.loads((src / f"{n}.json").read_bytes()) == row for n, row in enumerate(rows)))
        check(len((root / ".bridge-seen").read_bytes().splitlines()) == 2)
    print("PASS: isolated import, validation, symlink and overlap refusal, deduplication")


class CLI(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "Use --source FOLDER or --self-check.\n")


def main():
    parser = CLI(description=__doc__, allow_abbrev=False)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--source", help="Authorized dedicated JSON folder (read-only)")
    group.add_argument("--self-check", action="store_true", help="Use isolated synthetic data only")
    args = parser.parse_args()
    if args.self_check:
        self_check()
    elif args.source.strip():
        root = Path.home() / "Library/Application Support/DesktopPetShare"
        print("imported=%d duplicate=%d pending=%d rejected=%d" % transfer(Path(args.source), root))
    else:
        parser.error("Empty source")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError):
        sys.exit("Import failed. Check folder access, links, overlap and available storage.")
