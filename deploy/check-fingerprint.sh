#!/usr/bin/env bash
# NapCat 反检测生效验收清单（无需登录 QQ 即可执行）
# 用法: bash check-fingerprint.sh
# 全部 PASS 才说明镜像自带的反检测层真正生效了。

PASS=0
FAIL=0

chk() {
    local desc="$1" expect="$2" actual="$3"
    if [ "$expect" = "$actual" ]; then
        printf '  [PASS] %-42s %s\n' "$desc" "$actual"
        PASS=$((PASS + 1))
    else
        printf '  [FAIL] %-42s 期望=%s 实际=%s\n' "$desc" "$expect" "$actual"
        FAIL=$((FAIL + 1))
    fi
}

chk_contains() {
    local desc="$1" needle="$2" haystack="$3"
    if printf '%s' "$haystack" | grep -qF -- "$needle"; then
        printf '  [PASS] %-42s 命中 %s\n' "$desc" "$needle"
        PASS=$((PASS + 1))
    else
        printf '  [FAIL] %-42s 未命中 %s\n' "$desc" "$needle"
        FAIL=$((FAIL + 1))
    fi
}

chk_absent() {
    local desc="$1" needle="$2" haystack="$3"
    if printf '%s' "$haystack" | grep -qF -- "$needle"; then
        printf '  [FAIL] %-42s 仍存在 %s\n' "$desc" "$needle"
        FAIL=$((FAIL + 1))
    else
        printf '  [PASS] %-42s 已消除 %s\n' "$desc" "$needle"
        PASS=$((PASS + 1))
    fi
}

echo "== 1. 设备名（hostname 必须与 /etc/hostname 一致，且不是随机容器 ID）=="
HOSTNAME_UTS=$(docker exec napcat hostname 2>/dev/null)
HOSTNAME_FILE=$(docker exec napcat cat /etc/hostname 2>/dev/null)
chk "UTS hostname" "DESKTOP-K7M2Q9X" "$HOSTNAME_UTS"
chk "/etc/hostname 与 UTS 一致" "$HOSTNAME_UTS" "$HOSTNAME_FILE"

echo "== 2. DMI 主机信息（entrypoint 应伪造为通用 PC）=="
chk "product_name" "Standard PC" "$(docker exec napcat cat /sys/class/dmi/id/product_name 2>/dev/null)"
chk "sys_vendor" "Intel Corporation" "$(docker exec napcat cat /sys/class/dmi/id/sys_vendor 2>/dev/null)"
chk "board_name" "Default string" "$(docker exec napcat cat /sys/class/dmi/id/board_name 2>/dev/null)"

echo "== 3. 进程视图（PID1 应伪装成 /sbin/init / systemd）=="
CMDLINE=$(docker exec napcat sh -c 'tr "\0" " " < /proc/1/cmdline' 2>/dev/null | sed 's/ *$//')
chk "/proc/1/cmdline" "/sbin/init" "$CMDLINE"
chk_contains "/proc/1/stat 的 comm 为 (systemd)" "(systemd)" "$(docker exec napcat cat /proc/1/stat 2>/dev/null)"
NSPID=$(docker exec napcat sh -c 'awk "/^NSpid/{print \$2}" /proc/1/status' 2>/dev/null)
chk "/proc/1/status 的 NSpid" "1" "$NSPID"

echo "== 4. 容器痕迹 =="
if docker exec napcat ls /.dockerenv >/dev/null 2>&1; then
    printf '  [FAIL] %-42s 仍存在\n' "/.dockerenv"
    FAIL=$((FAIL + 1))
else
    printf '  [PASS] %-42s 已删除\n' "/.dockerenv"
    PASS=$((PASS + 1))
fi
chk_absent "mountinfo 不含 docker 路径" "docker" "$(docker exec napcat cat /proc/1/mountinfo 2>/dev/null)"
chk_absent "mountinfo 不含 overlay 文件系统" "overlay" "$(docker exec napcat cat /proc/1/mountinfo 2>/dev/null)"
CGROUP=$(docker exec napcat cat /proc/self/cgroup 2>/dev/null)
echo "  cgroup = $CGROUP"
# cgroup v2 + 私有 cgroup namespace 下，所有进程都显示 0::/ ，本来就不含容器字样；
# entrypoint 的 sed（/docker/ -> /system.slice/）在该环境下是空操作，也无法对子进程逐个覆盖。
# 因此验收口径是「不含任何容器运行时关键字」，而非强制 system.slice。
chk_absent "cgroup 不含容器运行时关键字" "docker" "$CGROUP"
chk_absent "cgroup 不含 containerd" "containerd" "$CGROUP"
chk_absent "cgroup 不含 lxc/podman" "podman" "$CGROUP"
chk_absent "cgroup 不含 kubepods" "kubepods" "$CGROUP"

echo "== 5. NapCat 反检测开关（bypass 六项必须全为 true）=="
BYPASS=$(docker exec napcat cat /app/napcat/config/napcat_876998406.json 2>/dev/null \
    | tr -d '\n' | sed -n 's/.*"bypass": *\({[^}]*}\).*/\1/p')
echo "  bypass = $BYPASS"
for k in hook window module process container js; do
    chk_contains "bypass.$k" "\"$k\": true" "$BYPASS"
done

echo
echo "结果: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
