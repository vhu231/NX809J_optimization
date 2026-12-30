# Unlock CN GMS 3.9-rm2 · 红魔 11 Pro+ 独立版

本项目参考 fei-ke 的 Unlock CN GMS v3.9（`com.fei_ke.unlockcngms`），为国行 NX809J 单独实现了两份功能声明的只读挂载和启动失败回退。原作者为 fei-ke。原版 ZIP、通用安装脚本和 Google 应用均未打包到本模块。

| 项目 | 适用范围 |
|---|---|
| Android 16 | 国行 NX809J，RedMagicOS 11.5.16，API 36，构建 `20261020.085611` |
| Android 17 | 国行 NX809J，RedMagicOS 12.0.18，API 37，构建 `20261215.171119` |
| 环境 | 对应系统的 KernelSU 环境分别为 3.3.1 和 3.3.2，需要支持早期启动阶段。无需 Meta Module |
| 模块 ID | `rm_cngms_nx809j` |
| 模块版本 | `3.9-rm2`，版本码 2 |
| Release 文件 | `Unlock-CN-GMS-3.9-rm2-NX809J-KSU-standalone.zip` |

安装时和每次开机时均按上表校验机型、国行地区及 API 与构建号的精确组合。其他固件或不匹配组合会拒绝安装，已安装的模块遇到不支持的系统会跳过挂载，记录 `skipped_firmware`。

## 作用与边界

模块只移除 `cn.google.services` 和 `com.google.android.feature.services_updater` 两条功能声明。两个挂载点都使用只读副本，原分区文件保持不变。两版固件中这两份原厂 XML 的内容与各自的权限、标签一致，沿用原有文件校验。此模块不修改魔姬助手、默认助理、按键、拖拽设置或语音权限。

| 原厂路径 | 原件 | 副本 | SELinux 标签类型 |
|---|---:|---:|---|
| `/system/etc/permissions/services.cn.google.xml` | 255 字节 | 154 字节 | `system_file` |
| `/vendor/etc/permissions/cn.google.services.xml` | 255 字节 | 154 字节 | `vendor_configs_file` |

此改动影响读取上述系统功能的应用。它不安装 Google 服务、不启用语音助手，也不更改安全校验。Root 或系统改动可能影响支付兼容性，无法保证 Google 钱包、地图时间轴或其他服务可用。[Google 钱包官方说明](https://support.google.com/wallet/answer/12200245?hl=zh-Hans)

## 安装与检查

1. 保存重要数据，先阅读[启动故障恢复步骤](../docs/recovery.md)。仅在固件及环境相符时使用。若有原版 Unlock CN GMS 或同 ID 版本正在生效，请先停用对应模块并完整重启，恢复原厂文件视图。
   若系统升级后旧版 `3.9-rm1` 已记录 `skipped_firmware`，两份原厂文件均未被挂载覆盖，且没有冲突模块，可以在 KernelSU 中直接安装同 ID 的 `3.9-rm2`。安装器仍须核对文件、权限和挂载状态。
2. 从 Release 下载上表列出的 ZIP，核对 SHA-256。使用 KernelSU 管理器在已开机的系统中安装。若固件、文件哈希、权限标签或挂载状态检查失败，请停止安装。
3. 保存工作后正常重启。挂载在早期启动阶段生效。若有其他待启用模块，它们也会随本次重启生效。
4. 可用普通 ADB 在安装前和重启后分别执行以下查询。连接多部设备时用 `adb -s` 指定目标。

~~~powershell
adb shell pm has-feature cn.google.services
adb shell pm has-feature com.google.android.feature.services_updater
~~~

目标固件在原厂状态下两项均为 `true`，生效后两项应为 `false`。Android 在返回 `false` 时可能同时给出退出码 1。查询结果只能说明声明状态。

## 回退

在 KernelSU 单独停用 `rm_cngms_nx809j` 并重启。临时挂载会在关机后消失。此模块不会清空 Google 应用数据或缓存。

开机脚本会验证两个原始文件和两个副本，随后挂载并再次核对。部分失败时尝试按相反顺序卸载本次已挂载的文件。若前次启动未到达 Android 开机完成回调，下次早期脚本运行时会尝试停用自身。此保护无法涵盖所有故障。[KernelSU 安全模式说明](https://kernelsu.org/zh_CN/guide/rescue-from-bootloop.html)

## 离线构建与验证

在本目录运行，使用 Python 3.11 或更高版本。默认仅用仓库内的源码与两个 XML 样本，输出 ZIP 和 SHA-256 文件到 `dist/`。

~~~powershell
python -B build.py
python -B -m unittest discover -s tests -v
~~~

如需复核 fei-ke 原始 v3.9 的两条处理规则，可在上述两步前通过环境变量 `UNLOCK_CN_GMS_ORIGINAL` 指定自行取得的原包路径。构建器会校验原包摘要及规则，不会执行其中的脚本。未指定此变量时无需原包。

在允许普通用户创建用户命名空间的 Linux 环境，可进一步运行隔离挂载测试。需要 `unshare`、`chroot` 和位于 `/usr/bin/busybox` 的静态 BusyBox。该测试执行打包后的脚本和实际的 tmpfs、文件绑定挂载，模拟 Android 属性、SELinux 标签和 KernelSU 安装器接口。它不操作手机。

两组固件分别在独立的命名空间中验证成功挂载、恢复原文件、上次启动不完整、跨版本组合拒绝、原件和副本损坏，以及中途挂载失败时的回退。隔离测试无法代替设备实际开机检查。

~~~sh
python3 -B tests/run_linux.py
~~~
