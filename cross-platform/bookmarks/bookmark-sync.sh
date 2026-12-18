#!/usr/bin/env bash
#
# 把 Chrome 书签同步到本机已安装的其他浏览器（Safari / Brave / Edge / Chromium /
# Vivaldi / Opera / Chrome Canary / ego lite / Yandex）。纯自动，不需要人工确认，适合 crontab。
#
# 流程：
#   1. 先比对，没有差异 → 直接退出，完全不打扰正在运行的浏览器。
#   2. 有差异 → 目标浏览器在运行就先退出它，写入书签，再重新打开；
#      不在运行就直接写入。
#
# 用法:
#   bookmark-sync.sh                    # 自动同步
#   bookmark-sync.sh --browsers brave   # 只同步指定浏览器，逗号分隔
#   bookmark-sync.sh --bar-only         # 只同步书签栏，不动「其他书签」
#   bookmark-sync.sh detect             # 打印探测结果
#   bookmark-sync.sh config             # 打印生效的配置与路径
#   bookmark-sync.sh restore            # 从最近备份恢复
#   bookmark-sync.sh --no-quit          # 浏览器在运行时跳过而不是退出重开
#
# 保留策略:
#   --keep-logs N      日志保留几个（默认 30，一天一个文件，即约 30 天）
#   --keep-backups N   每个浏览器保留几份备份（默认 30）
#   设成 0 表示不清理，全部保留。
#
# 配置:
#   ~/.config/bookmark-sync/config 里写 KEY=VALUE，可覆盖日志目录、备份份数等；
#   环境变量 BOOKMARK_SYNC_<KEY> 优先级更高。跑 config 子命令看当前生效值。
#
# crontab 示例（每天 10:01，直接指向仓库里的本文件）:
#   1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh > /dev/null 2>&1
#
# 注意: cron 需要在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里勾选
#       /usr/sbin/cron，否则读不到 Safari / Chrome 的书签文件。

set -uo pipefail

# 本文件是「bash + 内嵌 Python」的单文件脚本：上面是包装层，下面是主程序。
# 这样对外只需要暴露一个文件，crontab 直接指向仓库里的它即可，不用部署副本或软链接。
SELF="${BASH_SOURCE[0]}"
while [ -L "$SELF" ]; do
    target=$(readlink "$SELF")
    case "$target" in
        /*) SELF="$target" ;;
        *) SELF="$(cd "$(dirname "$SELF")" && pwd)/$target" ;;
    esac
done

PYTHON_BIN="${BOOKMARK_SYNC_PYTHON:-/usr/bin/python3}"

CONFIG_DIR="${BOOKMARK_SYNC_CONFIG_DIR:-$HOME/.config/bookmark-sync}"
CONFIG_FILE="$CONFIG_DIR/config"

# 配置文件与环境变量同名的键，环境变量优先
read_setting() {
    local key="$1" default="$2" value
    value="${!key:-}"
    if [ -z "$value" ] && [ -r "$CONFIG_FILE" ]; then
        value=$(sed -n "s/^[[:space:]]*${key#BOOKMARK_SYNC_}[[:space:]]*=[[:space:]]*//p" \
            "$CONFIG_FILE" 2>/dev/null | tail -1 | sed 's/^["'\'']//; s/["'\'']$//')
    fi
    printf '%s' "${value:-$default}"
}

# 产物（日志、备份、状态文件）默认放在缓存目录，删了也不影响书签本身
CACHE_DIR=$(read_setting BOOKMARK_SYNC_CACHE_DIR "$HOME/.cache/bookmark-sync")
LOG_DIR=$(read_setting BOOKMARK_SYNC_LOG_DIR "$CACHE_DIR/logs")
LOG_FILE="$LOG_DIR/bookmark_sync_$(date +%Y%m%d).log"
KEEP_LOGS=$(read_setting BOOKMARK_SYNC_KEEP_LOGS 30)
export BOOKMARK_SYNC_CACHE_DIR="$CACHE_DIR"

mkdir -p "$LOG_DIR"

log() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE"
}

clean_logs() {
    # 0 或非法值 → 不清理
    case "$KEEP_LOGS" in
        ''|*[!0-9]*|0) return 0 ;;
    esac
    local logs
    logs=$(ls -1t "$LOG_DIR"/bookmark_sync_*.log 2>/dev/null | tail -n +$((KEEP_LOGS + 1)))
    [ -n "$logs" ] && echo "$logs" | xargs rm -f
}

notify() {
    local title="$1"
    local message="$2"
    osascript -e "display notification \"$message\" with title \"$title\"" \
        >/dev/null 2>&1 || true
}

if [ ! -x "$PYTHON_BIN" ]; then
    log "ERROR 找不到 python3: $PYTHON_BIN"
    exit 1
fi

# ---------------------------------------------------------------- 参数解析

COMMAND="sync"
EXTRA_ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        sync|detect|config|restore)
            COMMAND="$1"
            shift
            ;;
        --keep-logs)
            [ $# -ge 2 ] || { echo "--keep-logs 需要一个数字" >&2; exit 1; }
            KEEP_LOGS="$2"
            shift 2
            ;;
        --keep-logs=*)
            KEEP_LOGS="${1#*=}"
            shift
            ;;
        --keep-backups)
            [ $# -ge 2 ] || { echo "--keep-backups 需要一个数字" >&2; exit 1; }
            EXTRA_ARGS+=("--keep-backups" "$2")
            shift 2
            ;;
        --keep-backups=*)
            EXTRA_ARGS+=("--keep-backups" "${1#*=}")
            shift
            ;;
        -h|--help)
            sed -n '2,33p' "$SELF" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

log "=== 开始: $COMMAND ${EXTRA_ARGS[*]:-} ==="

# ------------------------------------------------- 内嵌 Python 主程序，从 stdin 读入

run_python() {
    "$PYTHON_BIN" - "$@" <<'BOOKMARK_SYNC_PY'
#!/usr/bin/env python3
"""把 Chrome 书签同步到本机已安装的其他浏览器。

设计要点
- Chrome 是唯一数据源，其余浏览器都是同步目标。
- 每次运行自动探测本机安装了哪些浏览器，只同步「已安装 + 已有书签文件」的目标。
- Safari 写 Bookmarks.plist；Chromium 系（Brave / Edge / Chromium / Vivaldi / Opera /
  Chrome Canary / ego lite / Yandex）写各自的 Bookmarks JSON。
- 写入前按目标备份（保留最近 30 份），内容一致时跳过，退出码 0 表示无变化。

用法
    bookmark-sync.sh detect [--json] [--running-apps]   探测本机浏览器
    bookmark-sync.sh --browsers brave,safari [--bar-only] [--no-quit]
    bookmark-sync.sh restore [--browsers brave] [--no-quit]
    bookmark-sync.sh config                            打印生效的配置与路径

配置
    读取 ~/.config/bookmark-sync/config（KEY=VALUE），环境变量 BOOKMARK_SYNC_<KEY>
    优先级更高。可配置项: CACHE_DIR / BACKUP_DIR / STATE_FILE / LOG_DIR /
    KEEP_BACKUPS / KEEP_LOGS / QUIT_TIMEOUT / CHROME_PROFILE / APP_DIRS。

退出码: 0=无变化，2=有更新/已恢复，1=失败。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import plistlib
import shutil
import subprocess
import sys
import time
import uuid

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s INFO %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)

logger = logging.getLogger("bookmark-sync")


HOME = Path(os.environ.get("BOOKMARK_SYNC_HOME") or Path.home()).expanduser()

# 配置目录默认 ~/.config/bookmark-sync/config，KEY=VALUE 格式，
# shell 包装脚本与 python 主程序共用同一份，避免两边各写一套默认值。
CONFIG_DIR = Path(
    os.environ.get("BOOKMARK_SYNC_CONFIG_DIR") or HOME / ".config/bookmark-sync"
).expanduser()
CONFIG_FILE = CONFIG_DIR / "config"


def load_config() -> dict[str, str]:
    """读取 KEY=VALUE 配置，忽略注释、空行与无等号的行。"""
    values: dict[str, str] = {}
    if not CONFIG_FILE.is_file():
        return values
    for raw in CONFIG_FILE.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        value = value.strip().strip('"').strip("'")
        if value.startswith("~"):
            value = str(HOME) + value[1:]
        values[key.strip().upper()] = value
    return values


CONFIG = load_config()


def config_str(key: str, default: str = "") -> str:
    """取值优先级：环境变量 > 配置文件 > 内置默认。"""
    return os.environ.get(f"BOOKMARK_SYNC_{key}") or CONFIG.get(key) or default


def config_path(key: str, default: Path) -> Path:
    raw = config_str(key)
    return Path(raw).expanduser() if raw else default


def config_int(key: str, default: int) -> int:
    try:
        return int(config_str(key))
    except (TypeError, ValueError):
        return default


def config_bool(key: str, default: bool = False) -> bool:
    raw = config_str(key).strip().lower()
    if not raw:
        return default
    return raw in {"1", "true", "yes", "on"}


# 脚本自身的产物（备份、日志、状态文件）默认放在缓存目录，
# 系统清理缓存或手动删掉都不会影响书签本身，下次运行自动重建。
CACHE_DIR = config_path("CACHE_DIR", HOME / ".cache/bookmark-sync")
BACKUP_DIR = config_path("BACKUP_DIR", CACHE_DIR / "backup")
STATE_FILE = config_path("STATE_FILE", CACHE_DIR / "last_sync.json")

SUPPORT_DIR = HOME / "Library/Application Support"
CHROME_DATA_DIR = SUPPORT_DIR / "Google/Chrome"
SAFARI_BOOKMARK = HOME / "Library/Safari/Bookmarks.plist"

KEEP_BACKUPS = config_int("KEEP_BACKUPS", 30)
try:
    QUIT_TIMEOUT = float(config_str("QUIT_TIMEOUT", "20"))
except ValueError:
    QUIT_TIMEOUT = 20.0

APP_DIRS = [
    Path(p).expanduser()
    for p in config_str("APP_DIRS", "/Applications:{home}/Applications".format(home=HOME)).split(":")
    if p
]


@dataclass(frozen=True)
class ChromiumTarget:
    key: str
    name: str
    app_name: str
    data_dir: str
    app_bundles: tuple[str, ...]
    bookmarks_at_root: bool = False


# Chromium 系目标。app_name 同时用于 pgrep / osascript，必须与进程名一致。
CHROMIUM_TARGETS = (
    ChromiumTarget(
        "brave",
        "Brave",
        "Brave Browser",
        "BraveSoftware/Brave-Browser",
        ("Brave Browser.app",),
    ),
    ChromiumTarget(
        "edge",
        "Microsoft Edge",
        "Microsoft Edge",
        "Microsoft Edge",
        ("Microsoft Edge.app",),
    ),
    ChromiumTarget(
        "chromium",
        "Chromium",
        "Chromium",
        "Chromium",
        ("Chromium.app",),
    ),
    ChromiumTarget(
        "vivaldi",
        "Vivaldi",
        "Vivaldi",
        "Vivaldi",
        ("Vivaldi.app",),
    ),
    ChromiumTarget(
        "opera",
        "Opera",
        "Opera",
        "com.operasoftware.Opera",
        ("Opera.app",),
        bookmarks_at_root=True,
    ),
    ChromiumTarget(
        "chrome_canary",
        "Chrome Canary",
        "Google Chrome Canary",
        "Google/Chrome Canary",
        ("Google Chrome Canary.app",),
    ),
    ChromiumTarget(
        "ego_lite",
        "ego lite",
        "ego lite",
        "Citro Labs/ego lite",
        ("ego lite.app",),
    ),
    ChromiumTarget(
        "yandex",
        "Yandex",
        "Yandex",
        "Yandex/YandexBrowser",
        ("Yandex.app",),
    ),
)


# 已探测到但暂不支持写入的浏览器，只在 detect 里提示。
UNSUPPORTED_BROWSERS = (
    ("arc", "Arc", ("Arc.app",), "书签在 StorableSidebar.json，不是标准 Bookmarks 格式"),
    ("firefox", "Firefox", ("Firefox.app",), "使用 places.sqlite，需要单独实现"),
)


# ---------------------------------------------------------------- 探测


def spec_for(key: str) -> ChromiumTarget:
    return next(t for t in CHROMIUM_TARGETS if t.key == key)


def find_app(bundles: tuple[str, ...]) -> Path | None:
    """只认带 Contents/MacOS 的可执行 bundle。

    只看 .app 目录是否存在是不够的：曾经用软链接造过假 bundle，
    LaunchServices 会把它记住，导致系统提示「App 已损坏」。
    """
    for bundle in bundles:
        for app_dir in APP_DIRS:
            candidate = app_dir / bundle
            if (candidate / "Contents" / "MacOS").is_dir():
                return candidate
    return None


def is_running(app_name: str) -> bool:
    try:
        return (
            subprocess.run(
                ["pgrep", "-x", app_name],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            ).returncode
            == 0
        )
    except OSError:
        return False


def profile_label(target: ChromiumTarget, bookmark: Path) -> str:
    return "root" if target.bookmarks_at_root else bookmark.parent.name


def chromium_profile_dirs(target: ChromiumTarget) -> list[Path]:
    """找出该浏览器真实存在的 profile 目录。

    只看 Default / Profile N，且要求目录里有 Preferences 或 Bookmarks，
    避免把扩展目录（一堆随机字母）误当成 profile。
    """
    data_dir = SUPPORT_DIR / target.data_dir
    if target.bookmarks_at_root:
        if (data_dir / "Preferences").is_file() or (data_dir / "Bookmarks").is_file():
            return [data_dir]
        return []

    try:
        children = sorted(data_dir.iterdir())
    except OSError:
        return []

    dirs = []
    for child in children:
        if not child.is_dir():
            continue
        if child.name != "Default" and not child.name.startswith("Profile"):
            continue
        if (child / "Preferences").is_file() or (child / "Bookmarks").is_file():
            dirs.append(child)
    return dirs


def chromium_bookmark_files(target: ChromiumTarget) -> list[Path]:
    """返回各 profile 的书签文件路径。

    文件可能还不存在（浏览器从没存过书签），此时仍返回路径，由
    sync_chromium_target 按 Chrome 书签新建一份。
    """
    return [directory / "Bookmarks" for directory in chromium_profile_dirs(target)]


def empty_chromium_data() -> dict:
    """浏览器还没生成 Bookmarks 时用的骨架结构。"""

    def root(name: str, guid: str, root_id: str) -> dict:
        return {
            "children": [],
            "date_added": "0",
            "date_last_used": "0",
            "date_modified": "0",
            "guid": guid,
            "id": root_id,
            "name": name,
            "type": "folder",
        }

    return {
        "checksum": "",
        "roots": {
            "bookmark_bar": root("书签栏", "0bc5d13f-2cba-5d74-951f-3f233fe6c908", "1"),
            "other": root("其他书签", "82b081ec-3dd3-529c-8475-ab6c344590dd", "2"),
            "synced": root("移动设备书签", "4cf2e351-0e85-532b-bb37-df045d8f8d0f", "3"),
        },
        "version": 1,
    }


def detect() -> list[dict]:
    targets: list[dict] = []

    if SAFARI_BOOKMARK.is_file():
        targets.append(
            {
                "key": "safari",
                "name": "Safari",
                "kind": "safari",
                "app_name": "Safari",
                "installed": True,
                "running": is_running("Safari"),
                "files": [str(SAFARI_BOOKMARK)],
            }
        )

    for target in CHROMIUM_TARGETS:
        app = find_app(target.app_bundles)
        files = chromium_bookmark_files(target)
        # 只建了目录、没有 Preferences/Bookmarks 的空壳（例如残留配置）不算已安装
        if app is None and not files:
            continue
        targets.append(
            {
                "key": target.key,
                "name": target.name,
                "kind": "chromium",
                "app_name": target.app_name,
                "installed": app is not None,
                "running": is_running(target.app_name),
                "files": [str(p) for p in files],
            }
        )

    for key, name, bundles, reason in UNSUPPORTED_BROWSERS:
        if find_app(bundles) is None:
            continue
        targets.append(
            {
                "key": key,
                "name": name,
                "kind": "unsupported",
                "app_name": name,
                "installed": True,
                "running": is_running(name),
                "files": [],
                "reason": reason,
            }
        )

    return targets


# ---------------------------------------------------------------- 数据源


def read_chrome_roots(profile: str) -> dict:
    directory = CHROME_DATA_DIR / profile
    # 新版 Chrome（约 140+）登录账号后会把书签改成账号书签 AccountBookmarks，
    # 本地 Bookmarks 文件随之消失，再退一步用上一版 Bookmarks.bak。
    candidates = [
        directory / "Bookmarks",
        directory / "AccountBookmarks",
        directory / "Bookmarks.bak",
    ]

    for bookmark in candidates:
        if not bookmark.is_file():
            continue
        with bookmark.open(encoding="utf-8") as f:
            data = json.load(f)

        roots = data.get("roots") or {}
        bar = (roots.get("bookmark_bar") or {}).get("children") or []
        other = (roots.get("other") or {}).get("children") or []

        if not bar and not other:
            continue

        if bookmark.name != "Bookmarks":
            logger.info(
                "Chrome 书签已改成账号书签，使用 %s 作为数据源", bookmark.name
            )
        return {"bookmark_bar": bar, "other": other}

    raise RuntimeError(
        "找不到 Chrome 书签文件，已尝试: %s（检查 Chrome 是否登录账号、权限是否足够）"
        % "、".join(str(p) for p in candidates)
    )


def canonical(nodes) -> list:
    out = []
    for node in nodes:
        if node.get("type") == "folder":
            out.append(
                (
                    "folder",
                    node.get("name", ""),
                    canonical(node.get("children") or []),
                )
            )
        else:
            out.append(("url", node.get("name", ""), node.get("url", "")))
    return out


def fingerprint(items) -> str:
    """仅用于调试对比（当前流程走 canonical 结构比较）。"""
    payload = json.dumps(items, ensure_ascii=False, sort_keys=True)
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def safari_canonical(nodes) -> list:
    out = []
    for node in nodes:
        bookmark_type = node.get("WebBookmarkType")
        if bookmark_type == "WebBookmarkTypeList":
            out.append(
                (
                    "folder",
                    node.get("Title", ""),
                    safari_canonical(node.get("Children") or []),
                )
            )
        elif bookmark_type == "WebBookmarkTypeLeaf":
            out.append(
                (
                    "url",
                    (node.get("URIDictionary") or {}).get("title", ""),
                    node.get("URLString", ""),
                )
            )
        else:
            out.append(("other", bookmark_type, node.get("Title", "")))
    return out


# ---------------------------------------------------------------- 转换


def chrome_to_chromium(node) -> dict:
    converted = {
        "date_added": node.get("date_added", "0"),
        "date_last_used": "0",
        "guid": node.get("guid") or str(uuid.uuid4()),
        "id": "0",
        "name": node.get("name", ""),
        "type": node.get("type", "url"),
    }

    if converted["type"] == "folder":
        converted["children"] = [
            chrome_to_chromium(child) for child in node.get("children") or []
        ]
        converted["date_modified"] = node.get("date_modified", "0")
    else:
        converted["url"] = node.get("url", "")

    return converted


def chrome_to_safari(node) -> dict:
    if node["type"] == "folder":
        return {
            "Children": [
                chrome_to_safari(child) for child in node.get("children") or []
            ],
            "Title": node.get("name", ""),
            "WebBookmarkType": "WebBookmarkTypeList",
            "WebBookmarkUUID": str(uuid.uuid4()).upper(),
        }

    return {
        "URIDictionary": {"title": node.get("name", "")},
        "URLString": node.get("url", ""),
        "WebBookmarkType": "WebBookmarkTypeLeaf",
        "WebBookmarkUUID": str(uuid.uuid4()).upper(),
    }


def max_id(nodes, current: int = 0) -> int:
    for node in nodes:
        try:
            current = max(current, int(node.get("id", 0)))
        except (TypeError, ValueError):
            pass
        if node.get("children"):
            current = max_id(node["children"], current)
    return current


def renumber(nodes, start: int) -> int:
    for node in nodes:
        start += 1
        node["id"] = str(start)
        if node.get("children"):
            start = renumber(node["children"], start)
    return start


# ---------------------------------------------------------------- 备份


def backup_dir_for(key: str) -> Path:
    return BACKUP_DIR / key


def backup_file(source: Path, key: str, label: str) -> Path:
    """按目标 + profile 分别备份，避免多 profile 的备份互相覆盖。"""
    target_dir = backup_dir_for(key)
    target_dir.mkdir(parents=True, exist_ok=True)
    backup = target_dir / (
        f"{source.name}.{label}.{datetime.now():%Y%m%d_%H%M%S_%f}"
    )
    shutil.copy2(source, backup)
    logger.info("备份完成: %s", backup)
    return backup


def clean_backups(key: str, keep: int | None = None):
    keep = KEEP_BACKUPS if keep is None else keep
    # 0 或负数 → 不清理，全部保留
    if keep <= 0:
        return
    target_dir = backup_dir_for(key)
    if not target_dir.is_dir():
        return
    backups = sorted(
        (p for p in target_dir.iterdir() if p.is_file()),
        key=lambda p: p.stat().st_mtime,
    )
    for stale in backups[:-keep]:
        stale.unlink(missing_ok=True)


def latest_backup(key: str, label: str | None = None) -> Path | None:
    target_dir = backup_dir_for(key)
    candidates: list[Path] = []
    if target_dir.is_dir():
        candidates = [p for p in target_dir.iterdir() if p.is_file()]

    # 兼容旧版本脚本的备份位置
    if key == "safari" and not candidates and BACKUP_DIR.is_dir():
        candidates = [
            p for p in BACKUP_DIR.iterdir() if p.name.startswith("Bookmarks.plist.")
        ]

    if label:
        tagged = [p for p in candidates if f".{label}." in p.name]
        if tagged:
            candidates = tagged

    if not candidates:
        return None

    return max(candidates, key=lambda p: p.stat().st_mtime)


# ---------------------------------------------------------------- 退出/重启
def app_path(app_name: str) -> Path | None:
    """把进程名映射回真实 bundle 路径。

    用路径而不是名字去调 osascript / open：名字会走 LaunchServices 的名字解析，
    一旦注册表里有同名脏条目（例如早先测试留下的假 bundle），就会打开错东西。
    """
    return find_app((f"{app_name}.app",))


def quit_app(app_name: str) -> bool:
    """让目标浏览器优雅退出，否则它退出时会把内存里的旧书签写回磁盘。"""
    if not is_running(app_name):
        return True

    logger.info("正在退出 %s 以便安全写入书签...", app_name)
    path = app_path(app_name)
    script = (
        f'tell application "{path}" to quit'
        if path is not None
        else f'tell application "{app_name}" to quit'
    )
    subprocess.run(
        ["osascript", "-e", script],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )

    deadline = time.monotonic() + QUIT_TIMEOUT
    while time.monotonic() < deadline:
        if not is_running(app_name):
            logger.info("%s 已退出", app_name)
            return True
        time.sleep(0.5)

    logger.warning(
        "%s 在 %.0f 秒内未退出，发送 TERM", app_name, QUIT_TIMEOUT
    )
    subprocess.run(
        ["pkill", "-TERM", "-x", app_name],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )

    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if not is_running(app_name):
            return True
        time.sleep(0.5)

    logger.error("%s 无法退出，跳过以免书签被覆盖", app_name)
    return False


def relaunch_app(app_name: str):
    logger.info("重新打开 %s", app_name)
    path = app_path(app_name)
    subprocess.run(
        ["open", "-a", str(path) if path is not None else app_name],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


# ---------------------------------------------------------------- 写入


def atomic_write(path: Path, data: bytes):
    mode = (path.stat().st_mode & 0o777) if path.exists() else 0o600
    tmp = path.with_name(f".{path.name}.tmp{os.getpid()}")
    tmp.write_bytes(data)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


# ---------------------------------------------------------------- 同步


@dataclass
class SyncResult:
    key: str
    name: str
    changed: bool = False
    count: int = 0
    profiles: list = None
    error: str | None = None

    def __post_init__(self):
        if self.profiles is None:
            self.profiles = []

    def as_dict(self) -> dict:
        return {
            "key": self.key,
            "name": self.name,
            "changed": self.changed,
            "count": self.count,
            "profiles": self.profiles,
            "error": self.error,
        }


def plan_safari(roots) -> tuple[dict, list, bool]:
    """返回 (plist 内容, 目标 Children, 是否需要更新)。只读，不写文件。"""
    with SAFARI_BOOKMARK.open("rb") as f:
        safari = plistlib.load(f)

    bar = next(
        (x for x in safari.get("Children", []) if x.get("Title") == "BookmarksBar"),
        None,
    )
    if bar is None:
        raise RuntimeError("找不到 Safari BookmarksBar")

    desired = [chrome_to_safari(node) for node in roots["bookmark_bar"]]
    changed = safari_canonical(bar.get("Children") or []) != safari_canonical(desired)
    return safari, desired, changed


def sync_safari(
    safari: dict, desired: list, keep_backups: int | None = None
) -> SyncResult:
    result = SyncResult("safari", "Safari", profiles=["BookmarksBar"])
    result.count = len(desired)
    result.changed = True

    bar = next(
        x for x in safari.get("Children", []) if x.get("Title") == "BookmarksBar"
    )

    backup_file(SAFARI_BOOKMARK, "safari", "BookmarksBar")

    bar["Children"] = desired
    atomic_write(
        SAFARI_BOOKMARK,
        plistlib.dumps(safari, fmt=plistlib.FMT_BINARY),
    )
    # 不要 killall cfprefsd：那会连带打断输入法、菜单栏等所有偏好缓存，
    # 曾把系统中文输入法从已选输入源里弄丢。Safari 启动时会重新读这个 plist。
    clean_backups("safari", keep_backups)
    logger.info("Safari 同步完成，书签栏 %d 项", result.count)
    return result


def plan_chromium(
    target: ChromiumTarget,
    files: list[Path],
    roots,
    bar_only: bool,
) -> list[tuple[Path, str, dict, dict]]:
    """先把每个 profile 要改的内容算出来，不改文件、不碰浏览器。"""
    plans = []
    sections = ["bookmark_bar"] if bar_only else ["bookmark_bar", "other"]

    for bookmark in files:
        profile = profile_label(target, bookmark)
        if bookmark.is_file():
            try:
                with bookmark.open(encoding="utf-8") as f:
                    data = json.load(f)
            except (OSError, json.JSONDecodeError) as exc:
                logger.warning("%s 读取失败，跳过: %s (%s)", target.name, bookmark, exc)
                continue
        else:
            data = empty_chromium_data()

        root_nodes = data.get("roots") or {}
        pending = {}
        for section in sections:
            source = roots.get(section) or []
            if not source:
                continue
            existing = (root_nodes.get(section) or {}).get("children") or []
            desired = [chrome_to_chromium(node) for node in source]
            if canonical(existing) == canonical(desired):
                continue
            pending[section] = desired

        plans.append((bookmark, profile, data, pending))

    return plans


def sync_chromium_target(
    target: ChromiumTarget,
    plans: list[tuple[Path, str, dict, dict]],
    roots,
    keep_backups: int | None = None,
) -> SyncResult:
    result = SyncResult(target.key, target.name)

    for bookmark, profile, data, pending in plans:
        root_nodes = data.get("roots") or {}

        result.profiles.append(profile)
        result.count = max(result.count, len(roots["bookmark_bar"]))

        if not pending:
            continue

        result.changed = True

        if bookmark.exists():
            backup_file(bookmark, target.key, profile)
        else:
            logger.info(
                "%s(%s) 还没有书签文件，按 Chrome 书签新建: %s",
                target.name,
                profile,
                bookmark,
            )

        next_id = max(
            [
                max_id((root_nodes.get(s) or {}).get("children") or [])
                for s in root_nodes
            ]
            + [
                int((root_nodes.get(s) or {}).get("id") or 0)
                for s in root_nodes
                if str((root_nodes.get(s) or {}).get("id") or "").isdigit()
            ],
            default=0,
        )
        for section, desired in pending.items():
            next_id = renumber(desired, next_id)
            root_nodes.setdefault(section, {})["children"] = desired

        data["roots"] = root_nodes
        # Chromium 自己会重算 checksum，置空即视为「无需校验」
        data["checksum"] = ""

        atomic_write(
            bookmark,
            (
                json.dumps(data, ensure_ascii=False, indent=3) + "\n"
            ).encode("utf-8"),
        )
        logger.info(
            "%s(%s) 同步完成，更新 %s，书签栏 %d 项",
            target.name,
            profile,
            ", ".join(sorted(pending)),
            len(roots["bookmark_bar"]),
        )

    if result.changed:
        clean_backups(target.key, keep_backups)

    return result


def run_sync(
    browsers: list[str],
    bar_only: bool,
    profile: str,
    quit_apps: bool,
    keep_backups: int | None = None,
) -> int:
    targets = {t["key"]: t for t in detect()}
    roots = read_chrome_roots(profile)

    selected = []
    for key, target in targets.items():
        if target["kind"] == "unsupported":
            logger.info("%s 已安装但不支持同步: %s", target["name"], target["reason"])
            continue
        if browsers and key not in browsers:
            continue
        if not target["files"]:
            logger.info(
                "%s 已安装但找不到 profile 目录（没启动过），跳过", target["name"]
            )
            continue
        selected.append(target)

    if browsers:
        known = sorted(
            k for k, t in targets.items() if t["kind"] != "unsupported"
        )
        unknown = [k for k in browsers if k not in targets]
        for key in unknown:
            logger.error(
                "未知的浏览器: %s（可用: %s）", key, ", ".join(known)
            )
        if unknown:
            write_state({"ok": False, "changed": [], "results": []})
            return 1
        for key in browsers:
            if targets[key]["kind"] == "unsupported":
                logger.error(
                    "%s 不支持同步: %s",
                    targets[key]["name"],
                    targets[key]["reason"],
                )
                write_state({"ok": False, "changed": [], "results": []})
                return 1

    if not selected:
        if browsers:
            logger.error(
                "指定的浏览器都没有可同步的 profile: %s", ",".join(browsers)
            )
            write_state({"ok": False, "changed": [], "results": []})
            return 1
        logger.info("没有需要同步的目标浏览器")
        write_state({"ok": True, "changed": [], "results": []})
        return 0

    results: list[SyncResult] = []
    errors = 0

    for target in selected:
        app_name = target["app_name"]
        was_running = target["running"]
        try:
            # 先算清要改什么，没变更就根本不碰浏览器
            if target["kind"] == "safari":
                safari, desired, changed = plan_safari(roots)
                if not changed:
                    results.append(SyncResult("safari", "Safari", profiles=["BookmarksBar"]))
                    continue
                runner = lambda: sync_safari(  # noqa: E731
                    safari, desired, keep_backups
                )
            else:
                spec = spec_for(target["key"])
                plans = plan_chromium(
                    spec, [Path(p) for p in target["files"]], roots, bar_only
                )
                if not any(pending for _, _, _, pending in plans):
                    results.append(
                        SyncResult(
                            target["key"],
                            target["name"],
                            profiles=[p for _, p, _, _ in plans],
                            count=len(roots["bookmark_bar"]),
                        )
                    )
                    continue
                runner = lambda: sync_chromium_target(  # noqa: E731
                    spec, plans, roots, keep_backups
                )

            if was_running and not quit_apps:
                logger.warning(
                    "%s 正在运行，按 --no-quit 跳过以免书签被它的内存状态覆盖",
                    target["name"],
                )
                results.append(
                    SyncResult(
                        target["key"],
                        target["name"],
                        error="浏览器正在运行，已跳过",
                    )
                )
                errors += 1
                continue

            if was_running:
                logger.info("%s 正在运行，先退出再同步", target["name"])
                if not quit_app(app_name):
                    results.append(
                        SyncResult(
                            target["key"],
                            target["name"],
                            error="无法退出浏览器，已跳过",
                        )
                    )
                    errors += 1
                    continue

            results.append(runner())

        except Exception as exc:  # noqa: BLE001 - 单个目标失败不影响其他目标
            logger.error("%s 同步失败: %s", target["name"], exc)
            results.append(
                SyncResult(target["key"], target["name"], error=str(exc))
            )
            errors += 1
        finally:
            if was_running and quit_apps and not is_running(app_name):
                relaunch_app(app_name)

    for result in results:
        if result.error is None and not result.changed:
            logger.info("%s 已是最新，跳过", result.name)

    changed = [r.key for r in results if r.changed and not r.error]
    write_state(
        {
            "ok": errors == 0,
            "changed": changed,
            "results": [r.as_dict() for r in results],
            "synced_at": datetime.now().isoformat(timespec="seconds"),
        }
    )

    if errors:
        return 1
    return 2 if changed else 0


def write_state(payload: dict):
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )


# ---------------------------------------------------------------- 恢复


def run_restore(browsers: list[str], quit_apps: bool) -> int:
    targets = {t["key"]: t for t in detect()}
    keys = browsers or [k for k, t in targets.items() if t["kind"] != "unsupported"]

    errors = 0
    recovered = 0
    for key in keys:
        target = targets.get(key)
        if target is None:
            logger.warning("未检测到浏览器: %s", key)
            errors += 1
            continue

        if key == "safari":
            label = "BookmarksBar"
            destinations = [SAFARI_BOOKMARK]
        else:
            label = None
            destinations = [Path(p) for p in target["files"]]

        if not destinations:
            logger.warning("%s 还没有书签文件，无法恢复", target["name"])
            errors += 1
            continue

        app_name = target["app_name"]
        was_running = is_running(app_name)

        if was_running and quit_apps:
            if not quit_app(app_name):
                errors += 1
                continue
        elif was_running:
            logger.warning(
                "%s 正在运行，按 --no-quit 跳过恢复以免书签被它的内存状态覆盖",
                target["name"],
            )
            errors += 1
            continue

        restored = 0
        for destination in destinations:
            latest = latest_backup(
                key, label or profile_label(spec_for(key), destination)
            )
            if latest is None:
                continue
            shutil.copy2(latest, destination)
            logger.info("%s 恢复完成: %s -> %s", target["name"], latest, destination)
            restored += 1

        if not restored:
            if browsers:
                logger.warning("%s 没有可用备份，无法恢复", target["name"])
                errors += 1
            else:
                logger.info("%s 没有可用备份，跳过", target["name"])

        if was_running and quit_apps:
            relaunch_app(app_name)

        if restored:
            recovered += restored

    if errors:
        return 1
    return 2 if recovered else 0


# ---------------------------------------------------------------- CLI


def parse_args(argv):
    parser = argparse.ArgumentParser(description="Chrome 书签同步到本机其他浏览器")
    sub = parser.add_subparsers(dest="command", required=True)

    detect_parser = sub.add_parser("detect", help="探测本机浏览器")
    detect_parser.add_argument("--json", action="store_true", help="输出 JSON")
    detect_parser.add_argument(
        "--running-apps",
        action="store_true",
        help="只输出正在运行的目标浏览器进程名",
    )

    sub.add_parser("config", help="打印生效的配置与路径")

    sync_parser = sub.add_parser("sync", help="同步 Chrome 书签到其他浏览器")
    sync_parser.add_argument(
        "--browsers",
        action="extend",
        nargs="+",
        default=[],
        metavar="KEY",
        help="只同步指定浏览器：--browsers brave safari / --browsers brave,safari / 可重复",
    )
    sync_parser.add_argument("--bar-only", action="store_true", help="只同步书签栏")
    sync_parser.add_argument(
        "--chrome-profile",
        default=config_str("CHROME_PROFILE", "Default"),
    )
    sync_parser.add_argument(
        "--no-quit",
        action="store_true",
        help="目标浏览器正在运行时跳过而不是先退出（默认会退出→同步→重开）",
    )
    sync_parser.add_argument(
        "--keep-backups",
        type=int,
        default=KEEP_BACKUPS,
        help=f"每个浏览器保留几份备份，默认 {KEEP_BACKUPS}，0 表示不清理",
    )

    restore_parser = sub.add_parser("restore", help="从备份恢复")
    restore_parser.add_argument(
        "--browsers",
        action="extend",
        nargs="+",
        default=[],
        metavar="KEY",
        help="只恢复指定浏览器：--browsers brave safari / --browsers brave,safari / 可重复",
    )
    restore_parser.add_argument(
        "--no-quit",
        action="store_true",
        help="恢复时不要退出正在运行的浏览器（默认会退出→恢复→重开）",
    )

    return parser.parse_args(argv)


def split_keys(raw) -> list[str]:
    """把 --browsers 的多种写法（列表 / 逗号 / 空格分隔）统一成 key 列表。"""
    if not raw:
        return []
    if isinstance(raw, str):
        raw = [raw]
    keys: list[str] = []
    for item in raw:
        for part in str(item).replace(",", " ").split():
            key = part.strip().lower()
            if key and key not in keys:
                keys.append(key)
    return keys


def main(argv=None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])

    if args.command == "config":
        print(f"配置文件      {CONFIG_FILE}" + ("" if CONFIG_FILE.is_file() else "（不存在，使用默认值）"))
        print(f"缓存目录      {CACHE_DIR}")
        print(f"备份目录      {BACKUP_DIR}")
        print(f"状态文件      {STATE_FILE}")
        print(f"日志目录      {CACHE_DIR / 'logs'}")
        print(f"保留备份      {KEEP_BACKUPS} 份")
        print(f"退出超时      {QUIT_TIMEOUT:g} 秒")
        print(f"Chrome profile {config_str('CHROME_PROFILE', 'Default')}")
        print(f"应用目录      {':'.join(str(p) for p in APP_DIRS)}")
        return 0

    if args.command == "detect":
        targets = detect()
        if args.running_apps:
            for target in targets:
                if target["kind"] != "unsupported" and target["running"]:
                    print(target["app_name"])
            return 0
        if args.json:
            print(json.dumps(targets, ensure_ascii=False, indent=2))
            return 0
        for target in targets:
            state = "运行中" if target["running"] else "未运行"
            if target["kind"] == "unsupported":
                print(f"- {target['name']}: 不支持同步（{target['reason']}）")
                continue
            files = ", ".join(target["files"]) or "无书签文件"
            print(f"- {target['name']} ({target['key']}): {state} | {files}")
        return 0

    if args.command == "sync":
        try:
            return run_sync(
                split_keys(args.browsers),
                args.bar_only,
                args.chrome_profile,
                not args.no_quit,
                args.keep_backups,
            )
        except RuntimeError as exc:
            logger.error("同步中止: %s", exc)
            return 1

    if args.command == "restore":
        return run_restore(split_keys(args.browsers), not args.no_quit)

    return 1


if __name__ == "__main__":
    sys.exit(main())
BOOKMARK_SYNC_PY
}

ARGS=("$COMMAND")
if [ "${#EXTRA_ARGS[@]}" -gt 0 ]; then
    ARGS+=("${EXTRA_ARGS[@]}")
fi

case "$COMMAND" in
    detect|config)
        run_python "${ARGS[@]}" 2>&1 | tee -a "$LOG_FILE"
        status=${PIPESTATUS[0]}
        log "=== $COMMAND 结束: exit=$status ==="
        exit "$status"
        ;;
esac

run_python "${ARGS[@]}" 2>&1 | tee -a "$LOG_FILE"
status=${PIPESTATUS[0]}

# 退出码约定: 0=无变化 2=已同步 1=失败
case "$status" in
    0)
        log "=== 完成: 已是最新，无需同步 ==="
        ;;
    2)
        if [ "$COMMAND" = "restore" ]; then
            log "=== 完成: 书签已从备份恢复 ==="
            notify "书签已恢复" "已从备份恢复浏览器书签"
        else
            log "=== 完成: 书签已同步 ==="
            notify "书签已同步" "Chrome 书签已同步到本机其他浏览器"
        fi
        ;;
    *)
        log "=== 失败: exit=$status ==="
        notify "书签同步失败" "详见 $LOG_FILE"
        ;;
esac

clean_logs
exit "$status"
