# NapCat 部署与封号处置手册（SOP）

对应服务器：`liushu` / `192.168.0.2`（ZT `10.110.0.2`），账号 `876998406`（晚晚）。

本目录是**可直接执行**的部署定义，不是示例。改动前先读完「封号时间线」。

---

## 封号时间线（2026-11 ~ 12）

| 时间 | 事件 |
|---|---|
| 11-16 06:24 | 容器重建升级到 `v4.18.42`（新随机容器 ID） |
| 11-16 07:13 | 重建后 49 分钟首次掉线 |
| 11-17 / 11-19 / 11-24 | 反复掉线，均能自动快速登录恢复 |
| 11-21 04:11 | `KickedOffLine 你的账号当前登录已失效` |
| 11-30 04:10 | 3 条 `EventChecker Failed ... sendMsg` |
| 11-30 04:56 | **静默掉线**（无 KickedOffLine，上游 issue #2071 已知 bug），此后无法登录 |
| 11-30 ~ 12-01 | 每 2 分钟刷一张二维码 → `ErrType:1 ErrCode:3`（=二维码过期），30 小时累计 **524 张二维码 / 536 条错误** |
| 12-01 | 手机侧确认账号被冻结 |

**三个根因（都已定位到代码/配置层）：**

1. **反检测开关全关**：运行时日志 `bypass:{hook:false,window:false,module:false,process:false,container:false,js:false}`，
   而源码 `config.ts` 的 `BypassOptionsSchema` 默认值六项全是 `true`，WebUI 有「反检测开关配置」页。
2. **镜像自带反检测层空转**：`entrypoint.sh` 靠 `mount --bind` 伪造 DMI / mountinfo / cmdline / cgroup 并把 hostname 归一为
   `localhost`，但容器 `CapEff=00000000a80425fb`（无 `CAP_SYS_ADMIN`），全部 `|| true` 静默失败。
   实测：hostname 仍是随机容器 ID `980f7e544ad6`、`/etc/hostname` 却是 `localhost`、DMI 泄露真实主板 `H81H3-CM`。
3. **登录失败无熔断**：掉线后无限重刷二维码，本身就是风控触发器。

**已排除**：出口是家宽（非机房 IP）、容器未走代理、日发送量 9~75 条（非刷屏）、QQ 数据目录 7 月起未变（设备指纹稳定）。

---

## 目录文件

| 文件 | 作用 |
|---|---|
| `docker-compose.yml` | 部署定义：固定 `hostname`、`cap_add SYS_ADMIN`、放开 seccomp、`restart: unless-stopped` |
| `check-fingerprint.sh` | 反检测生效验收清单（9 组检查，无需登录 QQ） |
| `login-guard.sh` | 登录守护：连续失败即熔断 `docker stop`，**绝不自动重启** |
| `napcat-guard.service` / `.timer` | systemd 单元，每分钟跑一次守护 |

---

## 首次部署 / 重建容器

```bash
# 1) 备份（data 目录约 575MB，先 df -h 确认空间）
mkdir -p /www/napcatqq/backup
tar czf /www/napcatqq/backup/config-$(date +%F).tar.gz -C /www/napcatqq config
docker inspect napcat > /www/napcatqq/backup/napcat-inspect-$(date +%F).json
# data 目录只在改动前做一次快照即可：tar czf ... -C /www/napcatqq data

# 2) 上传本目录到服务器
scp -r deploy/* root@192.168.0.2:/www/napcatqq/deploy/

# 3) 起容器（bind 卷不受 docker rm 影响，登录态与设备指纹保留）
cd /www/napcatqq/deploy && docker compose up -d

# 4) 验收
bash /www/napcatqq/deploy/check-fingerprint.sh   # 必须全部 PASS
```

> **顺序不可反**：改 hostname + 开反检测 = 一次性「新设备」，必须在**解封后首次登录之前**完成。

## 打开反检测开关

`/www/napcatqq/config/napcat.json` 与 `napcat_876998406.json` 中，把 `bypass` 六项全部改为 `true`
（或走 WebUI「反检测配置」页），然后 `docker restart napcat`。日志须出现：

```
[Napi2NativeLoader] 已启用Bypass
Framework模式Bypass配置: {hook:true, window:true, module:true, process:true, container:true, js:true}
```

## 收紧 seccomp（阶段 A 验收通过后，可选）

`seccomp=unconfined` 让容器具备 mount 能力，逃逸面偏大。收紧做法：以 Docker 默认 profile 为基底，
只追加 `mount`、`umount2`、`sethostname`、`setdomainname` 四个 syscall，存为 `seccomp-napcat.json`，
然后把 compose 里 `seccomp:unconfined` 换成 `seccomp:./seccomp-napcat.json`，重新 `up -d` 并重跑验收。

无论哪种，都保持 `no-new-privileges:true`、不挂 `docker.sock`、不使用 `--privileged`。

## 封号处置 SOP

1. **先熔断**：`docker stop napcat`，别让它继续刷二维码（或等守护自动熔断）。
2. **人工解封**：走 QQ 安全中心申诉/解密，无法自动化。
3. **清历史设备**：手机 QQ → 设置 → 设备管理，删掉旧的 12 位容器 ID 设备记录。
4. **再登录**：恢复 `webui.json` 的 `autoLoginAccount`，**在同一家宽网络下用 WebUI 扫码**
   （控制台二维码 2 分钟就过期，人来不及扫）。
5. **观察 72 小时**：掉线次数、`ErrCode`、消息收发是否正常；反检测生效属回归高风险点，异常立即回滚
   （compose 去掉 `cap_add` / `seccomp` 后 `up -d`，`config`、`data` 卷不动即回到原状）。
6. **复盘**：把本次时间线补进上面的表格，提交仓库。

## 已知约束

- 上游（Docker Hub `mlikiowa` + GitHub `NapNeko/NapCat-Docker`）已于 2026-11 删库，`latest` 不存在，
  镜像只能用本仓库归档的 tarball `docker load` 导入，**tag 必须固定**。
- QQNT 客户端版本 `3.2.34-53644`。社区对「回退 3.2.22 规避风控」意见不一，且有降级后被
  「请下载最新版QQ」拒绝的案例 —— **不在主号上降级**，需要验证只能用小号灰度。
- 掉线告警**不得走 QQ**（掉线时正好发不出去）。邮件通知在 `login-guard.sh` 中预留但未启用：
  需要时放 `/www/napcatqq/secrets/mail.env`（权限 600，不进 git）并置 `MAIL_ENABLED=1`。
