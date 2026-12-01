#!/usr/bin/env bash
# NapCat 登录守护：一次失败即熔断，绝不自动重启。
#
# 为什么不做自动重启：重启风暴 = 连续的无效登录尝试，社区大量案例因此被直接
# 冻结。上一轮封号期间 NapCat 每 2 分钟刷一张二维码、30 小时刷了 524 张，
# 这里就是要把那种循环掐死。
#
# 用法: 由 napcat-guard.timer 每分钟调用一次（也可手动执行）
# 邮件通知: 预留但默认关闭 —— 存在 /www/napcatqq/secrets/mail.env 且
#           MAIL_ENABLED=1 时才发信（本轮未启用，先不配置）。

set -u

GUARD_DIR=/www/napcatqq/guard
STATE_FILE=$GUARD_DIR/state
LOG_FILE=$GUARD_DIR/guard.log
MAIL_ENV=/www/napcatqq/secrets/mail.env
COOLDOWN=7200 # 熔断后 120 分钟内不再重复告警
ERR_THRESHOLD=3 # 3 分钟内累计这么多条登录错误 → 熔断

mkdir -p "$GUARD_DIR"

ts() { date '+%F %T'; }

log() {
    echo "[$(ts)] $*" | tee -a "$LOG_FILE"
}

notify() {
    # $1 = 标题, $2 = 正文
    log "NOTIFY $1 | $2"
    [ -f "$MAIL_ENV" ] || return 0 # 未配置邮件 → 仅记日志
    # shellcheck disable=SC1090
    . "$MAIL_ENV"
    [ "${MAIL_ENABLED:-0}" = "1" ] || return 0
    curl -sS --max-time 30 \
        --url "smtps://${SMTP_HOST:-smtp.qq.com}:${SMTP_PORT:-465}" \
        --ssl-reqd \
        --user "${SMTP_USER:?}:${SMTP_PASS:?}" \
        --mail-from "${SMTP_USER}" \
        --mail-rcpt "$MAIL_TO" \
        -H "Subject: $1" \
        -H "Content-Type: text/plain; charset=utf-8" \
        --data-binary "$2" \
        >/dev/null 2>&1 || log "邮件发送失败"
}

last_breach() {
    [ -f "$STATE_FILE" ] || { echo 0; return; }
    cat "$STATE_FILE"
}

in_cooldown() {
    local now last
    now=$(date +%s)
    last=$(last_breach)
    [ $((now - last)) -lt "$COOLDOWN" ]
}

# 容器不存在（被人 rm 了）
if ! docker inspect napcat >/dev/null 2>&1; then
    log "napcat 容器不存在，跳过"
    exit 0
fi

RUNNING=$(docker inspect napcat --format '{{.State.Running}}' 2>/dev/null)

# ---------- 容器未运行：不自动拉起，只在状态变化时提醒一次 ----------
if [ "$RUNNING" != "true" ]; then
    if [ "$(cat "$GUARD_DIR/last_state" 2>/dev/null)" != "stopped" ]; then
        echo stopped >"$GUARD_DIR/last_state"
        notify "NapCat 已停止" "容器 napcat 处于停止状态，守护不会自动拉起（避免登录风暴）。需要恢复时人工执行 docker start napcat。"
    fi
    exit 0
fi

echo running >"$GUARD_DIR/last_state"

# ---------- 容器在跑：检测登录失败风暴 ----------
RECENT=$(docker logs --since 3m napcat 2>&1)
ERRS=$(printf '%s\n' "$RECENT" | grep -ac 'ErrCode:' || true)
QR=$(printf '%s\n' "$RECENT" | grep -ac '二维码已保存' || true)
OK=$(printf '%s\n' "$RECENT" | grep -ac -e '登录成功' -e '自动快速登录成功' -e '账号状态变更为在线' || true)

if [ "$OK" -gt 0 ]; then
    # 有成功登录，清掉熔断计时，恢复正常
    rm -f "$STATE_FILE"
    exit 0
fi

if [ "$ERRS" -ge "$ERR_THRESHOLD" ] || [ "$QR" -ge "$ERR_THRESHOLD" ]; then
    if in_cooldown; then
        exit 0
    fi
    date +%s >"$STATE_FILE"
    docker stop napcat >/dev/null 2>&1 || true
    TAIL=$(printf '%s\n' "$RECENT" | grep -a 'ErrCode:' | tail -5)
    notify "NapCat 登录失败已熔断" "3 分钟内 ErrCode=$ERRS 二维码=$QR，已 docker stop napcat，120 分钟内不再尝试。请人工处理后 docker start napcat。
---
$TAIL"
fi
