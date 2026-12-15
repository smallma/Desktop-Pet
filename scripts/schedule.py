#!/usr/bin/env python3
"""Preview or manage Desktop Pet LaunchAgents for the current macOS user."""

import argparse
import hashlib
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

BUNDLE = "local.desktop-pet.share"
SCRIPTS = {"news": "collect_news.py", "bridge": "bridge.py"}
INTERVALS = {"news": 7200, "bridge": 60}
NAMES = {"news": "公開新聞", "bridge": "訊息匯入", "login": "登入啟動"}
HERE = Path(__file__).resolve().parent


class Refused(Exception):
    pass


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise Refused("參數不符，請使用 --help 查看用法。")


def options(argv):
    parser = Parser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--feed", action="append", help="Public HTTPS feed, repeatable")
    parser.add_argument("--model", help="Optional local model identifier for news")
    parser.add_argument("--source", help="Dedicated input directory for bridge.py")
    parser.add_argument("--login", action="store_true", help="Launch the installed app at login")
    parser.add_argument("--disable", choices=NAMES, help="Remove one managed schedule")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Preview only (default)")
    mode.add_argument("--apply", action="store_true", help="Apply selected changes to the current user")
    mode.add_argument("--self-check", action="store_true", help="Test synthetic schedules offline")
    args = parser.parse_args(argv)
    if args.source is not None:
        if not args.source.strip() or not Path(args.source).expanduser().is_absolute():
            raise Refused("請指定已授權的專用收件來源絕對路徑。")
        args.source = Path(args.source)
    if args.disable and (args.feed or args.model or args.source or args.login):
        raise Refused("停用與啟用請分開執行。")
    if args.model and not args.feed:
        raise Refused("--model 需要搭配 --feed。")
    for value in args.feed or []:
        url = urlsplit(value)
        if (url.scheme != "https" or not url.hostname or url.username is not None
                or url.port not in (None, 443) or "." not in url.hostname
                or url.hostname.endswith((".local", ".localhost", ".internal", ".lan"))
                or not url.hostname[-1].isalpha()):
            raise Refused("新聞來源須為無帳密的公開 HTTPS 網址。")
    return args


def plan(args, home):
    tools = home / "Library/Application Support/DesktopPetShare/Tools"
    jobs = {}
    if args.disable:
        return {args.disable: None}
    if args.source:
        source = args.source.expanduser().absolute()
        if args.apply and not source.is_dir():
            raise Refused("訊息匯入來源資料夾不存在。")
        jobs["bridge"] = ["--source", str(source)]
    if args.feed:
        jobs["news"] = [value for url in args.feed for value in ("--feed", url)]
        if args.model:
            jobs["news"].extend(["--model", args.model])
    if args.login:
        app = home / "Applications/Desktop Pet.app"
        if args.apply:
            info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            if app.is_symlink() or info.get("CFBundleIdentifier") != BUNDLE:
                raise Refused("登入啟動只適用於已安裝的分享版。")
        jobs["login"] = ["/usr/bin/open", "-g", str(app)]
    for key in jobs:
        job = {"Label": BUNDLE + "." + key, "RunAtLoad": True}
        if key in SCRIPTS:
            script = tools / SCRIPTS[key]
            job["ProgramArguments"] = [sys.executable, "-I", "-B", str(script)] + jobs[key]
            job["StartInterval"] = INTERVALS[key]
        else:
            job["ProgramArguments"] = jobs[key]
        job["Comment"] = marker(key, plistlib.dumps(job))
        jobs[key] = job
    return jobs


def marker(key, data):
    return BUNDLE + ".managed.v1." + key + "." + hashlib.sha256(data).hexdigest()


def owned_file(path):
    if path.is_symlink():
        raise Refused("目標是符號連結，已停止。")
    if not path.exists():
        return False
    stat = path.stat()
    if not path.is_file() or stat.st_uid != os.getuid() or stat.st_mode & 0o022:
        raise Refused("目標檔案類型、擁有者或權限不符。")
    return True


def validate_plist(data, key):
    job = plistlib.loads(data)
    if (not isinstance(job, dict) or job.get("Label") != BUNDLE + "." + key
            or job.pop("Comment", None) != marker(key, plistlib.dumps(job))):
        raise Refused("排程不受本工具管理，或內容已由其他工具修改。")
    return True


def self_check():
    home = Path("/synthetic")
    test_args = ["--source", "/synthetic/input", "--feed", "https://feed.example/rss",
                 "--feed", "https://feed.example/atom", "--model", "test-model", "--login"]
    args = options(test_args)
    jobs = plan(args, home)
    if (args.apply or set(jobs) != set(NAMES) or jobs["news"]["StartInterval"] != 7200
            or jobs["bridge"]["StartInterval"] != 60 or "StartInterval" in jobs["login"]
            or jobs["login"]["ProgramArguments"][-1] != str(home / "Applications/Desktop Pet.app")
            or jobs["news"]["ProgramArguments"][4:] != test_args[2:-1]
            or jobs["bridge"]["ProgramArguments"][4:] != test_args[:2]):
        raise Refused("排程參數驗證失敗。")
    for key, job in jobs.items():
        validate_plist(plistlib.dumps(job), key)
        for change in ({"Label": "custom"}, {"RunAtLoad": False}, {"Comment": ""}):
            try:
                validate_plist(plistlib.dumps(dict(job, **change)), key)
            except Refused:
                continue
            raise Refused("排程管理標記驗證失敗。")
        if plan(options(["--disable", key]), home) != {key: None}:
            raise Refused("排程停用範圍驗證失敗。")
    print("PASS: offline schedule defaults, intervals, arguments, management markers and removal scope")
    return 0


def prepare_script(key, target):
    prefix = b"# "
    if owned_file(target):
        header, _, content = target.read_bytes().partition(b"\n")
        if header != prefix + marker(key, content).encode():
            raise Refused("現有工具未受管理或已被修改，已保留。")
    source = HERE / SCRIPTS[key]
    if source.is_symlink() or not source.is_file():
        raise Refused("找不到本次排程所需的工具。")
    data = source.read_bytes()
    compile(data, SCRIPTS[key], "exec")
    return prefix + marker(key, data).encode() + b"\n" + data


def write_file(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
        temp = Path(file.name)
        try:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def launch(*command):
    return subprocess.run(["/bin/launchctl", *command], stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30)


def apply_job(home, key, job):
    domain = f"gui/{os.getuid()}"
    label = BUNDLE + "." + key
    path = home / "Library/LaunchAgents" / (label + ".plist")
    tools = home / "Library/Application Support/DesktopPetShare/Tools"
    for folder in (path.parent, tools.parent, tools):
        if folder.is_symlink():
            raise Refused("管理目錄不能是符號連結。")
    existing = owned_file(path) and validate_plist(path.read_bytes(), key)
    if job is None and not existing:
        return
    target = data = None
    if job and key in SCRIPTS:
        target = tools / SCRIPTS[key]
        data = prepare_script(key, target)
    # A matching label alone never grants permission to unload a job.
    running = launch("print", domain + "/" + label)
    if running.returncode == 0:
        expected = os.fsencode("path = " + str(path))
        if not existing or expected not in (line.strip() for line in running.stdout.splitlines()):
            raise Refused("同名排程來源不符，已停止。")
        if launch("bootout", domain, str(path)).returncode:
            raise Refused("無法卸載原排程，已保留設定。")
    elif launch("print", domain).returncode:
        raise Refused("請在已登入的 macOS 圖形工作階段執行。")
    if job is None:
        path.unlink()
        return
    if target:
        write_file(target, data)
    write_file(path, plistlib.dumps(job))
    if launch("bootstrap", domain, str(path)).returncode:
        raise Refused("排程檔已寫入，但載入失敗。請先檢查登入項目和執行權限。")


def main(argv):
    args = options(argv)
    if args.self_check:
        return self_check()
    home = Path.home()
    jobs = plan(args, home)
    if not jobs:
        print("未選取排程。請用 --help 查看選項。")
        return 0
    if args.apply and (sys.platform != "darwin" or os.getuid() == 0):
        raise Refused("僅限一般使用者在 macOS 上套用。")
    for key, job in jobs.items():
        action = "停用" if job is None else "啟用"
        interval = f"（每 {INTERVALS[key] // 60} 分鐘）" if job and key in INTERVALS else ""
        if args.apply:
            apply_job(home, key, job)
        print(("已" if args.apply else "僅預覽，將") + action + NAMES[key] + interval)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Refused as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, SyntaxError, plistlib.InvalidFileException, subprocess.SubprocessError):
        print("排程操作失敗，請檢查本機安裝檔、路徑與檔案權限。", file=sys.stderr)
        sys.exit(1)
