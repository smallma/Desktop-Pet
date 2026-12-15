#!/usr/bin/env python3
"""Inspect Git objects rather than a working copy. No upload, credentials or network needed."""
import argparse
import hashlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT = """ActivityCompanion Assist BeamScorch Blade BubbleCarousel BubbleDismissal Chatter
CodexResetMonitor ContextualReminders ConversationReview Dashboard DesktopPet Inbox Jarvis
LocalModelRecovery MeetingPresence ModelPolicy NewsPolicy NotifyMoves OnlineDialogues
PerimeterRoute PerimeterSprint PetDragBounds PetInteraction PetView PetVisibility PixelFX
RelatedConversation RelatedConversationRuntime ScreenReader SecondBrain Sessions Setup
ShareChecks SingleInstance SkinPackages SpeechBubble Volt WorkContext Wreck"""
ASSETS = {
    "assets/skins/cat/pet-atlas.json": "b846913a8a7c713e95a756be97e191b585a3115662dc6692482c7264dea37945",
    "assets/skins/cat/pet-atlas.png": "9cd13c55c6fd36ab2f902d5cff608b58d6dba22c7cdec368db0942c6030796ff",
    "assets/skins/cat/thumbnail.png": "e4c85b698e127f74b01b79036ba7211ad4dcd63f7bc6cef3136c553b54c343be",
    "docs/images/lucky-cat-banner.png": "4d2b4f8f0322ed1262ec3d7570299485cfffeed2df1e90c46990ca249327fcad",
}
FILES = {f"Sources/{name}.swift" for name in SWIFT.split()} | set(ASSETS)
FILES.update([".gitignore", "README.md", "install.md", "docs/architecture.md", "scripts/build.sh",
              "scripts/audit.py", "scripts/install.py", "scripts/bridge.py", "scripts/collect_news.py",
              "scripts/schedule.py"])
PATTERNS = {
    "key material": r"-----BEGIN (?:[A-Z0-9 ]+ )?(?:KEY|KEY BLOCK|CERTIFICATE)-----|(?:ssh-|ecdsa-|sk-)[\w@.-]+ +[A-Za-z0-9+/]{24}",
    "credential": r"(?:gh[pousr]_|github_pat_|sk-|xox[baprs]-|AIza)[\w-]{19,}|AKIA[A-Z0-9]{16}|eyJ[\w-]{10,}\.[\w-]{10,}\.",
    "encoded material": r"[a-zA-Z0-9+/]{90,}={0,2}",
    "identity or fingerprint": r"(?i)(?<![0-9a-f])(?:[0-9a-f]{40}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})(?![0-9a-f])",
    "home path": r"(?i)/(?:users|home|volumes)/[^\s]+|[a-z]:\\users\\",
    "mail": r"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}",
    "private IP": r"(?<!\d)(?:10\.\d+|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d+\.\d+",
    "local ID": r"(?<!\w)[A-Z][12]\d{8}(?!\w)|(?<!\d)09\d{2}[ -]?\d{3}[ -]?\d{3}(?!\d)",
    "hidden controls": r"[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069\ufeff]",
}


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def findings(text):
    for number, line in enumerate(text.splitlines(), 1):
        for kind, pattern in PATTERNS.items():
            checked = line.replace("notifications@github.com", "") if kind == "mail" else line
            if re.search(pattern, checked):
                yield number, kind


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--head", action="store_true", help="Inspect the committed tree and anonymous root commit")
    args = parser.parse_args()
    if args.head:
        raw = git("cat-file", "commit", "HEAD").decode()
        identity = r"Desktop Pet <desktop-pet@example\.invalid> [0-9]+ \+0000"
        if not re.fullmatch(r"tree [0-9a-f]+\nauthor " + identity + r"\ncommitter " + identity +
                            r"\n\nPublish macOS desktop pet and local setup guide\n", raw):
            sys.exit("Unexpected initial commit, signature, parent or metadata")
        tree = "HEAD"
    else:
        tree = git("write-tree").decode().strip()
    files = {}
    for entry in git("ls-tree", "-rz", tree).split(b"\0"):
        if not entry:
            continue
        meta, name = entry.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        if kind != "blob" or mode not in {"100644", "100755"}:
            sys.exit("Unsupported Git object or mode")
        files[name.decode()] = oid
    if set(files) != FILES:
        sys.exit(f"Unexpected file list: missing={len(FILES-files.keys())}, extra={len(files.keys()-FILES)}")
    flagged = False
    for name, oid in sorted(files.items()):
        data = git("cat-file", "blob", oid)
        if name in ASSETS:
            if hashlib.sha256(data).hexdigest() != ASSETS[name]:
                sys.exit("Asset changed since visual and metadata inspection")
            continue
        for number, kind in findings(data.decode("utf-8")):
            flagged = True
            print(f"{name}:{number} [{kind}]")
    if flagged:
        sys.exit("Review flagged lines locally")
    print(f"PASS: {len(files)} allowed files, asset hashes, text patterns and Git object modes")


if __name__ == "__main__":
    main()
