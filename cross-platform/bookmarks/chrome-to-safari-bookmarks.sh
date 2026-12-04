#!/usr/bin/env bash

set -o pipefail


BASE_DIR="$HOME/.scripts/auto-scripts"
PYTHON_SCRIPT="$BASE_DIR/chrome_to_safari.py"
LOG_DIR="$BASE_DIR/logs"
LOG_FILE="$LOG_DIR/chrome_to_safari_$(date '+%Y%m%d').log"


mkdir -p "$LOG_DIR"

log_message() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') INFO $1" | tee -a "$LOG_FILE"
}


run_python() {
    python3 "$PYTHON_SCRIPT" "$1" 2>&1 | tee -a "$LOG_FILE"
    return ${PIPESTATUS[0]}
}


SAFARI_WAS_RUNNING=false
check_safari() {
    if pgrep -x Safari >/dev/null; then
        SAFARI_WAS_RUNNING=true
        log_message "检测到 Safari 正在运行"
    else
        log_message "Safari 当前未运行"
    fi
}



stop_safari() {
    if [ "$SAFARI_WAS_RUNNING" = true ]; then
        log_message "关闭 Safari"
        osascript \
            -e 'tell application "Safari" to quit'
        sleep 3
    fi
}



start_safari() {
    if [ "$SAFARI_WAS_RUNNING" = true ]; then
        log_message "重新启动 Safari"
        open -a Safari
        sleep 5
    fi
}


sync_bookmarks() {
    log_message "开始同步 Chrome -> Safari"
    run_python sync
    RESULT=$?
    case "$RESULT" in
        0)
            log_message "Chrome书签无变化，跳过同步"
        ;;
        2)
            killall cfprefsd 2>/dev/null || true
            start_safari
            COUNT=$(cat "$BASE_DIR/.sync_count" 2>/dev/null || echo "?")
            log_message "同步完成，目录数量=$COUNT"
            osascript \
            -e "display notification \"Chrome书签已同步到Safari，共${COUNT}个目录\" with title \"书签同步\""
        ;;
        *)
            log_message "同步失败"
            exit 1
        ;;
    esac
}



restore_bookmarks() {
    log_message "开始恢复 Safari 书签"
    check_safari
    stop_safari
    run_python restore

    if [ $? -ne 0 ]; then
        log_message "恢复失败"
        exit 1
    fi

    killall cfprefsd 2>/dev/null || true
    start_safari
    log_message "恢复完成"
}



case "$1" in
    sync)
        sync_bookmarks
    ;;
    restore)
        restore_bookmarks
    ;;
    *)
        echo "Usage:"
        echo "$0 sync"
        echo "$0 restore"
        exit 1
    ;;
esac