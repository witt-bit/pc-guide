#!/bin/bash
#
# 把 Chrome 书签同步到本机已安装的其他浏览器（Safari / Brave / Edge / Chromium /
# Vivaldi / Opera / Chrome Canary）。纯自动，不需要人工确认，适合 crontab。
#
# 流程：
#   1. 先比对，没有差异 → 直接退出，完全不打扰正在运行的浏览器。
#   2. 有差异 → 目标浏览器在运行就先退出它，写入书签，再重新打开；
#      不在运行就直接写入。
#
# 用法:
#   bookmark-sync.sh                  # 自动同步
#   bookmark-sync.sh --browsers brave  # 只同步指定浏览器，逗号分隔
#   bookmark-sync.sh --bar-only       # 只同步书签栏，不动「其他书签」
#   bookmark-sync.sh detect           # 打印探测结果
#   bookmark-sync.sh restore          # 从最近备份恢复
#   bookmark-sync.sh --no-quit        # 浏览器在运行时跳过而不是退出重开
#
# 保留策略:
#   --keep-logs N      日志保留几个（默认 30，一天一个文件，即约 30 天）
#   --keep-backups N   每个浏览器保留几份备份（默认 30）
#   设成 0 表示不清理，全部保留。
#
# crontab 示例（每天 10:01）:
#   1 10 * * * /Users/you/.scripts/auto-scripts/bookmark-sync.sh > /dev/null 2>&1
#
# 注意: cron 需要在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里勾选
#       /usr/sbin/cron，否则读不到 Safari / Chrome 的书签文件。

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${BOOKMARK_SYNC_PYTHON:-/usr/bin/python3}"

# 产物（日志、备份、状态文件）全部放在缓存目录，删了也不影响书签本身
CACHE_DIR="${BOOKMARK_SYNC_CACHE_DIR:-$HOME/.cache/bookmark-sync}"
LOG_DIR="$CACHE_DIR/logs"
LOG_FILE="$LOG_DIR/bookmark_sync_$(date +%Y%m%d).log"
KEEP_LOGS=30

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

# 找到同步脚本：优先同目录，其次部署目录
INSTALL_DIR="$HOME/.scripts/auto-scripts"
find_script() {
    local candidate
    for candidate in "$SCRIPT_DIR/bookmark_sync.py" "$INSTALL_DIR/bookmark_sync.py"; do
        if [ -f "$candidate" ]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

PY_SCRIPT=$(find_script) || {
    log "ERROR 找不到 bookmark_sync.py（查找了 $SCRIPT_DIR 和 $INSTALL_DIR）"
    exit 1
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
        sync|detect|restore)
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
            sed -n '2,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

log "=== 开始: $COMMAND ${EXTRA_ARGS[*]:-} (script=$PY_SCRIPT) ==="

if [ "$COMMAND" = "detect" ]; then
    "$PYTHON_BIN" "$PY_SCRIPT" detect 2>&1 | tee -a "$LOG_FILE"
    status=${PIPESTATUS[0]}
    log "=== detect 结束: exit=$status ==="
    exit "$status"
fi

ARGS=("$COMMAND")
if [ "${#EXTRA_ARGS[@]}" -gt 0 ]; then
    ARGS+=("${EXTRA_ARGS[@]}")
fi

"$PYTHON_BIN" "$PY_SCRIPT" "${ARGS[@]}" 2>&1 | tee -a "$LOG_FILE"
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
