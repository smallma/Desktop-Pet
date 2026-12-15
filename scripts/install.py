#!/usr/bin/env python3
"""Build, stage or install the isolated macOS app. Never launch the GUI implicitly."""
import argparse
import hashlib
import http.client
import json
import os
import platform
import plistlib
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOME = Path.home()
DATA = HOME / "Library/Application Support/DesktopPetShare"
DEST = HOME / "Applications/Desktop Pet.app"
BIN = Path("Contents/MacOS/DesktopPetShare")
BUNDLE = "local.desktop-pet.share"
FEATURES = ("observe", "notes", "news", "accessibility", "ocr", "sessions")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def result(*cmd, **kw):
    return run(*cmd, stdout=subprocess.PIPE, **kw).stdout


def loopback(port, path, payload=None):
    # No automatic proxy discovery, redirect handling, or request logging.
    client = http.client.HTTPConnection("127.0.0.1", port, timeout=300 if payload else 5)
    try:
        body = None if payload is None else json.dumps(payload)
        client.request("GET" if body is None else "POST", "/api/v1/" + path, body,
                       {"Content-Type": "application/json"})
        response = client.getresponse()
        require(response.status == 200, "本機服務回應失敗，請檢查服務、模型與授權模式。")
        return json.loads(response.read(4 * 1024 * 1024))
    finally:
        client.close()


def model_settings(choice, allow_load):
    items = [m for m in loopback(1234, "models")["models"] if m.get("type") == "llm"]
    pairs = [(m["key"], inst["id"]) for m in items for inst in m.get("loaded_instances", [])
             if choice in ("auto", m["key"], inst["id"])]
    if not pairs and allow_load and choice != "auto" and any(m["key"] == choice for m in items):
        loaded = loopback(1234, "models/load", {"model": choice, "context_length": 16384})
        pairs = [(choice, loaded["instance_id"])]
    require(len(pairs) == 1, "需要唯一已載入的模型。請指定模型 ID，或指定本機模型 key 並加 --load。")
    key, instance = pairs[0]
    answer = loopback(1234, "chat", {"model": instance, "input": "Return only the integer 23.",
                                      "store": False, "stream": False, "integrations": [],
                                      "reasoning": "off", "temperature": 0, "max_output_tokens": 32})
    require(any(item.get("type") == "message" and item.get("content", "").strip() == "23"
                for item in answer["output"]), "模型未通過合成回覆測試，未寫入設定。")
    return {"key": key, "instance": instance}


def check_app(app, test=True):
    require(app.is_dir() and not app.is_symlink(), "找不到獨立版 App，或目標為符號連結。")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == BUNDLE and info.get("CFBundleExecutable") == BIN.name,
            "目標不是本專案的 App，請保留原檔。")
    run("/usr/bin/codesign", "--verify", "--strict", app)
    if test:
        run(app / BIN, "--self-check")


def fingerprints(root):
    return {p.relative_to(root): hashlib.sha256(p.read_bytes()).digest()
            for p in root.rglob("*") if p.is_file() and not p.is_symlink()}


def install(app, dest, upgrade):
    require(not dest.is_symlink() and not dest.parent.is_symlink(), "安裝位置不可為符號連結。")
    dest.parent.mkdir(parents=True, exist_ok=True)
    exists = dest.exists()
    if exists:
        check_app(dest, test=False)
        if fingerprints(dest) == fingerprints(app):
            print("App 內容相同，保留現有安裝。")
            return
        require(upgrade, "已有其他版本。確認要備份並更新後加 --upgrade。")
    with tempfile.TemporaryDirectory(dir=dest.parent) as folder:
        staged = Path(folder) / dest.name
        run("/usr/bin/ditto", app, staged)
        check_app(staged)
        backup = dest.with_name("Desktop Pet.backup-" + uuid.uuid4().hex[:12] + ".app")
        if exists:
            dest.rename(backup)
        try:
            require(not dest.exists() and not dest.is_symlink(), "目的位置已被使用。")
            staged.rename(dest)
        except Exception:
            if exists and not dest.exists():
                backup.rename(dest)
            raise
        if exists:
            print("原版已備份為", backup.name)


def prepare_data():
    require(not DATA.is_symlink(), "資料目錄不可為符號連結。")
    for folder in ("alerts", "Notes/Shared", "Notes/Projects", "Skins"):
        target = DATA / folder
        require(target.resolve() == DATA.resolve() / folder, "拒絕連結至其他資料夾。")
        target.mkdir(mode=0o700, parents=True, exist_ok=True)


def doctor():
    check_app(DEST)
    status = json.loads(result(DEST / BIN, "--settings-status"))
    status["inboxFolder"] = (DATA / "alerts").is_dir()
    status["notesFolder"] = (DATA / "Notes/Shared").is_dir()
    status["sessionHook"] = (HOME / ".claude/mods/session-status/hooks/scan.js").is_file()
    for port, route, label in [(1234, "models", "modelLoaded"), (1933, "system/status", "indexReady")]:
        try:
            reply = loopback(port, route)
            status[label] = (any(m.get("type") == "llm" and m.get("loaded_instances") for m in reply["models"])
                             if port == 1234 else reply["result"]["initialized"] is True)
        except (OSError, ValueError, TypeError, KeyError, http.client.HTTPException):
            status[label] = False
    print(json.dumps(status, sort_keys=True))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Build and run offline checks only")
    mode.add_argument("--stage", type=Path, help="Test installation into an empty directory")
    mode.add_argument("--install", action="store_true", help="Install under the current user's Applications")
    mode.add_argument("--configure", action="store_true", help="Configure an existing installation")
    mode.add_argument("--doctor", action="store_true", help="Verify app and probe local integrations")
    parser.add_argument("--upgrade", action="store_true", help="Back up and replace this app only")
    parser.add_argument("--start-server", action="store_true", help="Start the installed LM Studio CLI on loopback if offline")
    parser.add_argument("--model", help="auto, an exact model key or a loaded instance ID")
    parser.add_argument("--load", action="store_true", help="Allow loading the specified local model key")
    parser.add_argument("--enable", nargs="+", choices=FEATURES, default=[])
    parser.add_argument("--disable", nargs="+", choices=FEATURES, default=[])
    args = parser.parse_args()
    require(not args.upgrade or args.install, "--upgrade 只可搭配 --install。")
    require(not args.start_server or args.model, "--start-server 必須搭配 --model。")
    require(not args.load or args.model not in (None, "auto"), "--load 必須指定模型 key。")
    require(not set(args.enable).intersection(args.disable), "同一個功能不能同時開啟又關閉。")
    write_settings = bool(args.model or args.enable or args.disable)
    require(not write_settings or args.install or args.configure, "請搭配 --install 或 --configure。")
    require(sys.version_info >= (3, 9), "需要 Python 3.9 或更新版本。")
    require(platform.system() == "Darwin" and platform.machine() == "arm64" and
            int(platform.mac_ver()[0].split(".")[0]) >= 13, "需要 Apple Silicon 與 macOS 13 或更新版本。")
    result("xcrun", "--find", "swiftc")
    if args.doctor:
        doctor()
        return
    if not (args.install or args.check or args.configure or args.stage):
        print("環境通過，尚未變更。--check 只建置，--install 安裝至個人 Applications。")
        return
    if args.configure or args.install:
        require(subprocess.run(["/usr/bin/pgrep", "-x", BIN.name], stdout=subprocess.DEVNULL).returncode == 1,
                "請先退出 Desktop Pet 分享版。")
    if not args.configure:
        for helper in ("bridge.py", "collect_news.py", "schedule.py"):
            run(sys.executable, "-B", ROOT / "scripts" / helper, "--self-check")
        app = Path(result("/bin/zsh", ROOT / "scripts/build.sh").decode().strip())
        if args.check:
            print("建置與自測通過。", app.relative_to(ROOT))
            return
        if args.stage:
            require(not args.stage.is_symlink() and (not args.stage.exists() or not any(args.stage.iterdir())),
                    "暫存目錄必須為空。")
            install(app, args.stage / DEST.name, False)
            print("隔離安裝與自測通過，未寫入正式設定。")
            return
        install(app, DEST, args.upgrade)
    check_app(DEST, test=False)
    prepare_data()
    if write_settings:
        if args.start_server:
            try:
                loopback(1234, "models")
            except ConnectionRefusedError:
                cli = HOME / ".lmstudio/bin/lms"
                require(cli.is_file(), "找不到本機 LM Studio CLI，請先安裝並確認伺服器。")
                run(cli, "server", "start", "--port", "1234", "--bind", "127.0.0.1",
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=45)
        model = model_settings(args.model, args.load) if args.model else None
        payload = {"enable": args.enable, "disable": args.disable, "model": model}
        status = json.loads(result(DEST / BIN, "--apply-settings", input=json.dumps(payload).encode()))
        require(all(status[k] for k in args.enable) and not any(status[k] for k in args.disable)
                and (not model or status["modelConfigured"]), "設定回讀與預期不同。")
        print("指定設定已寫入並回讀。")
    print("Desktop Pet 已就緒，尚未啟動。")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, http.client.HTTPException, subprocess.SubprocessError) as exc:
        print(str(exc) if type(exc) is ValueError else "執行失敗，類型為 " + type(exc).__name__, file=sys.stderr)
        sys.exit(1)
