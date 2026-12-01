#!/usr/bin/env bash
# NapCat 配置准备（幂等，可重复执行）
#
#   bypass-on            把反检测开关六项全部打开（源码默认值就是 true）
#   bypass-show          只打印当前 bypass 值
#   autologin-off        关闭开机自动登录（避免容器起来就自动尝试登录）
#   autologin-on         恢复自动登录
#
# 用法: bash prepare-config.sh bypass-on

set -eu

CFG=/www/napcatqq/config
MODE=${1:-bypass-show}

bypass_on() {
    for f in "$CFG/napcat.json" "$CFG/napcat_876998406.json"; do
        [ -f "$f" ] || { echo "skip(不存在): $f"; continue; }
        sed -i \
            -e 's/"hook": false/"hook": true/' \
            -e 's/"window": false/"window": true/' \
            -e 's/"module": false/"module": true/' \
            -e 's/"process": false/"process": true/' \
            -e 's/"container": false/"container": true/' \
            -e 's/"js": false/"js": true/' \
            "$f"
        echo "bypass -> true: $f"
    done
}

bypass_show() {
    for f in "$CFG/napcat.json" "$CFG/napcat_876998406.json"; do
        [ -f "$f" ] || continue
        echo "== $f"
        tr -d '\n' <"$f" | sed -n 's/.*"bypass": *\({[^}]*}\).*/  bypass = \1/p'
        echo
    done
}

autologin() { # $1 = uin 或 空
    local f=$CFG/webui.json uin=$1
    [ -f "$f" ] || { echo "webui.json 不存在"; exit 1; }
    sed -i "s/\"autoLoginAccount\": \"[0-9]*\"/\"autoLoginAccount\": \"$uin\"/" "$f"
    echo "autoLoginAccount -> '${uin:-<空>}'"
}

case "$MODE" in
bypass-on) bypass_on ;;
bypass-show) bypass_show ;;
autologin-off) autologin "" ;;
autologin-on) autologin "876998406" ;;
*)
    echo "未知模式: $MODE"
    exit 1
    ;;
esac
