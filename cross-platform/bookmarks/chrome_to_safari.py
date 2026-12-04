#!/usr/bin/env python3


import json
import plistlib
import hashlib
import shutil
import uuid
import logging
import sys

from pathlib import Path
from datetime import datetime


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s INFO %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S"
)

logger = logging.getLogger(__name__)

BASE_DIR = (
    Path.home()
    /
    ".scripts/auto-scripts"
)


CHROME_BOOKMARK = (
    Path.home()
    /
    "Library/Application Support/Google/Chrome/Default/Bookmarks"
)

SAFARI_BOOKMARK = (
    Path.home()
    /
    "Library/Safari/Bookmarks.plist"
)

HASH_FILE = (
    BASE_DIR
    /
    ".chrome_bookmarks.sha256"
)


COUNT_FILE = (
    BASE_DIR
    /
    ".sync_count"
)


BACKUP_DIR = (
    BASE_DIR
    /
    "backup"
)

def load_chrome_children():
    with CHROME_BOOKMARK.open(encoding="utf-8") as f:
        data = json.load(f)

    return (
        data["roots"]
        ["bookmark_bar"]
        ["children"]
    )


def calculate_hash(children):
    content = json.dumps(
        children,
        ensure_ascii=False,
        sort_keys=True
    )

    return hashlib.sha256(content.encode("utf-8")).hexdigest()


def chrome_to_safari(node):
    if node["type"] == "folder":
        return {
            "Children": [
                chrome_to_safari(x)
                for x in node.get("children", [])
            ],

            "Title": node["name"],

            "WebBookmarkType":
                "WebBookmarkTypeList",

            "WebBookmarkUUID":
                str(uuid.uuid4()).upper()
        }

    return {
        "URIDictionary": {
            "title": node["name"]
        },
        "URLString":
            node["url"],
        "WebBookmarkType":
            "WebBookmarkTypeLeaf",
        "WebBookmarkUUID":
            str(uuid.uuid4()).upper()
    }


def find_bookmarks_bar(children):
    for item in children:
        if item.get("Title") == "BookmarksBar":
            return item

    raise RuntimeError(
        "找不到 Safari BookmarksBar"
    )


def backup_safari():
    BACKUP_DIR.mkdir(
        parents=True,
        exist_ok=True
    )

    backup = (
        BACKUP_DIR
        /
        f"Bookmarks.plist.{datetime.now():%Y%m%d_%H%M%S}"
    )

    shutil.copy2(
        SAFARI_BOOKMARK,
        backup
    )

    logger.info(
        "备份完成: %s",
        backup
    )


def clean_backup():
    backups = sorted(
        BACKUP_DIR.glob(
            "Bookmarks.plist.*"
        ),
        key=lambda x:x.stat().st_mtime
    )


    for item in backups[:-30]:
        item.unlink()

def sync():
    children = load_chrome_children()
    current_hash = calculate_hash(
        children
    )

    if HASH_FILE.exists():
        old_hash = HASH_FILE.read_text(
            encoding="utf-8"
        )

        if old_hash == current_hash:
            logger.info(
                "Chrome书签无变化"
            )
            sys.exit(0)


    logger.info(
        "检测到Chrome书签变化"
    )

    backup_safari()

    with SAFARI_BOOKMARK.open(
        "rb"
    ) as f:
        safari = plistlib.load(f)

    bar = find_bookmarks_bar(
        safari["Children"]
    )

    new_children = [
        chrome_to_safari(x)
        for x in children
    ]

    bar["Children"] = new_children
    with SAFARI_BOOKMARK.open("wb") as f:
        plistlib.dump(
            safari,
            f,
            fmt=plistlib.FMT_BINARY
        )

    HASH_FILE.write_text(
        current_hash,
        encoding="utf-8"
    )
    COUNT_FILE.write_text(
        str(len(children))
    )
    clean_backup()
    logger.info(
        "同步成功，目录数量=%d",
        len(children)
    )
    sys.exit(2)


def restore():
    backups = sorted(
        BACKUP_DIR.glob(
            "Bookmarks.plist.*"
        ),
        reverse=True
    )

    if not backups:
        raise RuntimeError(
            "没有备份文件"
        )
    latest = backups[0]
    shutil.copy2(
        latest,
        SAFARI_BOOKMARK
    )

    logger.info(
        "恢复完成: %s",
        latest
    )


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage sync|restore")
        sys.exit(1)


    if sys.argv[1] == "sync":
        sync()
    elif sys.argv[1] == "restore":
        restore()
    else:
        sys.exit(1)

