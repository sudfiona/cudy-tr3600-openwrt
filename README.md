# Cudy TR3600 v1 定制固件深度修复与零 Bug 编译方案

本项目针对 `kwrt-12.25.2026-mediatek-filogic-cudy_tr3600-v1-squashfs-sysupgrade.bin` 进行了完整的二进制解包（FIT Kernel + DTB + SquashFS）与官方参考文件 `Develop_files_for_TR3600`（`R126.dts`、`999-ubi-add-configurable-rootdev.patch`、中间固件 `cudy_tr3600-v1-sysupgrade_260715.bin`）逐行对比，彻底修复了**插件更新崩 LuCI、双分区内核补丁缺失、升级不切槽、风扇硬件驱动失效、PCIe/Wi-Fi 7 参数缺失、软件源版本/vermagic 冲突**等全部根因问题。

---

## 一、原固件 (`kwrt-12.25.2026`) 发现的全部根因 Bug

| # | 问题类别 | 原固件现状（已解包实证） | 后果 | 本项目修复方案 |
|---|---|---|---|---|
| **1** | **插件更新崩 LuCI (`luci.cbi.datatypes` 缺失)** | `luci-compat` 被标记为 `Auto-Installed: yes`（仅作为 `passwall2` 依赖附带安装）；且 `/etc/opkg/distfeeds.conf` 中 `kwrt_core`、`kwrt_luci`、`kwrt_kiddin9` 存在**3 个不同版本的 `luci-base`/`luci-compat`** (`27.357` / `27.352` / `26.356`) | 卸载/替换 PassWall2 或更新插件后 `luci-compat` 被误删或版本错配，OpenClash 直接报 `module 'luci.cbi.datatypes' not found` | 将 `luci-compat`、`luci-lua-runtime`、`luci-base` 永久固化为 `=y`；首次启动脚本锁定防止自动移除；采用官方 OpenWrt 25.12 统一源 + 自建同 vermagic 源 |
| **2** | **内核缺失双分区补丁** | 解包 `kwrt` 内核 `6.12.122` 确认：**完全没有** `boot_param`、`dual_boot`、`upgrade_image_slot`、`ubi.rootfs_volume`（官方中间固件 `6.12.93` 全部包含） | U-Boot 切到 Slot 1 (`rootfs2`) 时内核仍强行挂载 `rootfs`（Slot 0），导致内核与根文件系统/驱动版本错配或重启回退 | 完整合入 `999-ubi-add-configurable-rootdev.patch` 到 `target/linux/mediatek/patches-6.12/` |
| **3** | **Sysupgrade 破坏双分区 UBI 布局** | `kwrt` 的 `/lib/upgrade/nand.sh` 既不写入 `dual_boot.current_slot`，也不限制 `rootfs_data_max`（直接 `-m` 吞掉全部剩余空间）；镜像未预置 `/etc/fw_env.config` | 升级固件后 U-Boot 仍启动旧槽位；或 `rootfs_data` 占满空间导致另一槽位无法写入 | 预置 `/etc/fw_env.config`；重构 `platform.sh` + `nand.sh` + `stage2`，实现**真正的 A/B 双槽交替升级**（写非活跃槽、限制 `rootfs_data` 上限 120 MiB、原子切换槽位，新内核异常自动回滚旧槽） |
| **4** | **风扇硬件完全失效（DTS 错误）** | `kwrt` 的 DTS 误用 `pwm0`（PIN13）、缺少 GPIO 6 `regulator-fan-3p3v` 供电开关、缺少 GPIO 5 测速中断，且温控 `cooling-maps` 与基类 `mt7987.dtsi` 重复冲突 | 风扇断电不转或 PWM 调速失效 | 按 Cudy 官方硬件修正为 `pwm1_0`（PIN7、`pwms = <&pwm 1 50000 0>`）+ GPIO 6 `regulator-fan-3p3v` + GPIO 5 测速中断 + 无冲突温控曲线 |
| **5** | **PCIe / Wi-Fi 7 / PHY / 串口 / 按键 DTS 缺陷** | 缺少 `serial0` alias、`pci=pcie_bus_perf`、PCIe0 `reset-gpios` (GPIO 38)、MT7990 `ieee80211-freq-limit`、内建 2.5G PHY LED `i2p5gbe_led0_pins`、`spi-cal-*` 闪存校准参数；`mode` 开关极性反置 | Wi-Fi 7 复位/频段异常、网口灯异常、闪存无校准、串口 stdout 异常 | 全面按 `R126.dts` 及官方中间固件 DTB 修正，并保留 USB 3.0 与 `mediatek,nmbm` + Winbond/ESMT 闪存 OOB 兼容补丁 |
| **6** | **防火墙与内核模块版本冲突** | `kwrt` 在 25.12 上强行卸载 `firewall4` 改回旧版 `iptables-legacy`，且 `99-default-settings` 默认开启 `flow_offloading_hw=1`；第三方软件源与自编译内核 `vermagic` 不一致 | 升级 kmod 报 vermagic 错；硬件加速导致 OpenClash/PassWall2 透明代理断流 | 回归 OpenWrt 25.12 原生 `firewall4 (nftables)` + 内置全套透明代理 kmod；默认关闭硬件加速防断流；CI 开启 `CONFIG_ALL_KMODS=y` 并自动发布**同内核 vermagic 的 GitHub Pages 专属软件源** |

---

## 二、目录结构

```text
tr3600-fixed-firmware/
├── .github/workflows/
│   └── build-tr3600.yml                                          # 一键云编译 + 自动验证 + 自动发布匹配软件源
├── configs/
│   └── tr3600.config                                             # OpenWrt 25.12 零 Bug 配置（含 luci-compat/fw4/全 kmod）
├── files/
│   ├── etc/fw_env.config                                         # 预置 UBI u-boot-env 配置
│   └── etc/uci-defaults/99-tr3600-defaults                       # 首启保护脚本（锁 luci-compat、校准 fw_env、安全默认项）
├── hotfix/
│   └── fix-running-router.sh                                     # 当前路由器 SSH 急救脚本（先修好 LuCI 和升级脚本）
├── patches/
│   ├── 0001-mediatek-add-cudy-tr3600-v1-full-hardware-support.patch
│   ├── 0002-kernel-6.12-ubi-dual-boot-and-nmbm-fix.patch
│   └── 0003-base-files-tr3600-dual-boot-sysupgrade.patch
├── scripts/
│   └── apply-patches.sh                                          # Linux 本地/CI 一键打补丁脚本
└── README.md
```

---

## 三、使用步骤

### 第一步：先救活当前正在运行的路由器（1 分钟）

通过 SSH 登录当前 TR3600（或先上传 `hotfix/fix-running-router.sh` 到路由器 `/tmp/`）：

```sh
scp hotfix/fix-running-router.sh root@192.168.6.1:/tmp/
ssh root@192.168.6.1 "sh /tmp/fix-running-router.sh"
```

该脚本会立刻：
1. 重装/修复 `luci-compat` + `luci-lua-runtime`，清除 `/tmp/luci-*`，立即恢复 LuCI 管理页面；
2. 解除 `Auto-Installed: yes` 标记，防止后续装卸插件再次误删 `luci-compat`；
3. 修正 `/etc/fw_env.config` 并给当前 `/lib/upgrade/nand.sh` 打上临时切槽补丁，保证接下来刷入新固件时能安全引导。

### 第二步：编译零 Bug 完整固件（二选一）

> **为什么必须从源码重新编译，而不能直接改二进制 `.bin`？**
> 因为 `999-ubi-add-configurable-rootdev.patch` 修改了 Linux 6.12 内核 C 源码（`drivers/mtd/ubi/block.c` 与新增 `kernel/boot_param.c`），必须重新编译内核并使所有 `.ko` 模块与该内核 `vermagic` 严格一致。

#### 方式 A：GitHub Actions 免费一键云编译（推荐，无需本地 Linux）
1. 在 GitHub 新建仓库，把本目录 `tr3600-fixed-firmware/` 内全部文件推送上去；
2. 在仓库 **Settings → Pages → Build and deployment → Source** 选择 **GitHub Actions**（用于自动托管你的专属同 vermagic 软件源）；
3. 进入 **Actions → Build Cudy TR3600 v1 (OpenWrt 25.12 Zero-Bug) → Run workflow**，可自由勾选是否预装 OpenClash / PassWall2；
4. 编译完成后在 **Releases** 下载 `*-cudy_tr3600-v1-squashfs-sysupgrade.bin`！
   - 工作流会自动验证编译出的 `vmlinux` 包含双分区符号、`rootfs` 包含 `luci/cbi/datatypes.lua`、`fw_env.config` 和双槽升级脚本，**验证不通过直接报错中断，杜绝残次固件**。
   - 同时自动把本次编译的全部 `kmod-*` 和插件发布到你的 GitHub Pages，路由器内置软件源自动指向它——**以后随便 `apk upgrade` 或装任意内核模块，vermagic 和签名 100% 匹配！**

#### 方式 B：在本地 Linux / WSL2 / 云服务器编译
```bash
git clone --depth 1 --branch openwrt-25.12 https://github.com/openwrt/openwrt.git openwrt
./scripts/apply-patches.sh openwrt
cd openwrt
echo "src-git openclash https://github.com/vernesong/OpenClash.git;master" >> feeds.conf.default
./scripts/feeds update -a && ./scripts/feeds install -a
cp ../configs/tr3600.config .config
make defconfig
make download -j$(nproc)
make -j$(nproc)
```

### 第三步：安全刷入新固件

- **如果当前在 Cudy 原厂固件**：先在原厂页面刷入 `Develop_files_for_TR3600/Intermediate firmware/cudy_tr3600-v1-sysupgrade_260715.bin`，再刷入本项目编译的 `sysupgrade.bin`。
- **如果当前在 Kwrt / OpenWrt**：先运行第一步的 `fix-running-router.sh`，然后**不保留配置**刷入新固件（因为从 `firewall3/opkg` 迁移到 `firewall4/apk` 强烈建议不保留旧配置，避免残留冲突）：
  ```sh
  sysupgrade -n /tmp/openwrt-*-cudy_tr3600-v1-squashfs-sysupgrade.bin
  ```
- **以后每次升级新内核/新固件**：直接在 LuCI 页面上传新 `sysupgrade.bin`（可保留配置）即可！系统会自动写入**非活跃槽位**并切换 U-Boot 启动槽；万一新内核异常，U-Boot 会自动回退到上一个正常槽位，永不变砖。
