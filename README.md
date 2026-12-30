# NX809J Optimization

让国行红魔 11 Pro+ 长按电源键时调出 **Gemini 助理浮窗**，保留原厂 ROM。项目还提供亮屏语音唤醒、国行 GMS 适配、系统设置索引和回退工具。

## 适配环境

| 国行 NX809J 主用户 0 | Android | 构建 | Hey Google 对应的 Google 应用 |
|---|---|---|---|
| RedMagicOS 12.0.18 | 17（API 37） | `20261215.171119` | `17.88.13.ve.arm64` |
| RedMagicOS 11.5.16 | 16（API 36） | `20261020.085611` | `17.86.10.ve.arm64` |

请先将[回退与开机救援](docs/recovery.md)保存到电脑，再按模块说明操作。Google 应用版本限制针对语音底包安装。电源键模块独立工作。

[下载 v1.3.0 三个模块及校验清单](https://github.com/vhu231/NX809J_optimization/releases/tag/v1.3.0) · [历史版本](https://github.com/vhu231/NX809J_optimization/releases) · [国行与国际版差异](docs/voice-and-rom.md) · [构建方法](#校验与构建)

**从 Android 16 升级的用户**请先检查 `last-stage`。旧 ZIP 遇到新固件记录 `skipped_firmware` 是正常的保护行为。不要把旧权限文件装回新系统。请按下表确认模块各自的版本，[v1.2.0 发行页](https://github.com/vhu231/NX809J_optimization/releases/tag/v1.2.0)内的二进制文件只适用于旧适配环境。

## 按需求选择模块

只想长按电源键唤起 Gemini，先看第一行。三个模块可分别停用，无需全部安装。

| 需求 | 模块与说明 | 构建文件 |
|---|---|---|
| 电源键唤起 Gemini、恢复空绑定、可选拦截「拖入询问魔姬」 | [红魔 Gemini 助理 1.3.0](RedMagicGemini/README.md) · libxposed API 102 | `RedMagicGemini-1.3.0-api102.apk` |
| 缺少亮屏热词权限 | [RedMagic Hey Google 1.1.0](RedMagicHeyGoogle/README.md) · KernelSU | `RedMagic-HeyGoogle-NX809J-1.1.0-KSU.zip` |
| 调整两项国行 GMS 功能声明 | [Unlock CN GMS 3.9-rm2](RedMagicCnGms/README.md) · KernelSU，参考 fei-ke 的 v3.9 | `Unlock-CN-GMS-3.9-rm2-NX809J-KSU-standalone.zip` |

### 电源键与锁屏

1. 先确认 Google 服务和 Gemini 可用，将默认数字助理设为 Google，并在 Google 侧选择 Gemini。
2. 安装 APK，在 LSPosed 启用「红魔 Gemini 助理」，作用域选择 **系统界面**。如需单独拦截顶部魔姬入口，且魔姬仍启用，再勾选 **魔姬助手**。请勿勾选 Android 系统。重启并首次解锁。
3. 按[按键设置说明](RedMagicGemini/README.md)验证原生助理浮窗，再用带备份的工具调整按键。已正常工作的设备无需重复设置。验收时分别在桌面和亮屏锁定状态下长按电源键。个人操作仍可能要求解锁。

公开 APK 使用独立包名 `dev.nx809j.gemini` 和签名。迁移时先停用旧版，避免两个版本同时拦截按键。保留原设备的按键备份。

### 语音唤醒与 GMS

- 在仓库根目录用 PowerShell 运行 `.\tools\Check-HeyGoogle.ps1 -Hardware` 可通过普通 ADB 只读检查助理、权限和硬件服务。脚本不录音、不发送按键。字段解释见[语音诊断](docs/voice-and-rom.md)。
- 两个 ZIP 支持已核对的 KernelSU 3.3.1 和 3.3.2 早期启动环境，直接挂载只读副本，无需 Meta Module。请逐个核对安装条件。不要叠加修改同一文件的模块。
- **Hey Google 公开 ZIP 不含 Google APK。** 请按[离线提取步骤](RedMagicHeyGoogle/tools/README.md)准备 EA 11.0.12MR2 的原签名底包，放到手机内部存储的 `Download/NX809J-Velvet.apk`。旧版同 ID 模块目录中若仍有完全匹配的底包，安装器可直接复用。当前四个 Google 分包及原厂权限文件需与对应版本一致。
- 预装身份可能使 Google 应用额外获得 `WRITE_SETTINGS` 等权限。请先查看[权限与回退说明](RedMagicHeyGoogle/README.md)。系统改动可能影响 Google 钱包等服务，无法保证安全检查结果。
- 亮屏识别仍需本人完成 Voice Match。本项目没有增加息屏软件常听，也未验证硬件息屏唤醒可用。

## 系统研究与工具

| 资料 | 内容 |
|---|---|
| [国行系统设置索引](docs/settings.md) · [CSV](docs/settings.csv) | 95 项设置，包括 9 项隐藏入口。仅列静态字段和适用条件 |
| [双 ROM 离线检索](docs/rom-comparison.html) · [逐文件 CSV](docs/rom-packages.csv) | 国行 B13MR 与国际版 EA 11.0.12MR2，362 个基础包名、1,155 条固件文件记录。解压源码后用浏览器本地打开 HTML |
| [助理与硬件唤醒分析](docs/voice-and-rom.md) | 区分电源键、语音交互服务、热词授权与硬件模型登记 |
| [模块回退与开机救援](docs/recovery.md) | 按键还原、KernelSU 安全模式及限定模块的停用工具 |

## 校验与构建

下载后可用 `Get-FileHash -Algorithm SHA256 <文件路径>` 与对应发行版提供的校验清单逐项核对。公开 APK 的签名证书 SHA-256 如下。

```text
f310d18e86ba1bf7da90cc9dff86fa4d9d931aab85e42344cac25132346f09d7
```

Windows 下使用 PowerShell 7.2+ 和 Python 3.11+。APK 另需 JDK 17、Android SDK Build Tools 36.0.0 和 SDK 平台，详情见[构建说明](RedMagicGemini/README.md)。在仓库根目录执行下列命令，安装包分别输出到各模块的 `dist/` 目录。个人构建会生成本机独立签名。

```powershell
.\RedMagicGemini\build.ps1
.\RedMagicGemini\tests\power.tests.ps1
.\RedMagicGemini\tests\repair.tests.ps1
python -B -m unittest discover -s RedMagicGemini/tests -p test_compat.py -v
python -B RedMagicHeyGoogle/build.py
python -B -m unittest discover -s RedMagicHeyGoogle/tests -v
python -B RedMagicCnGms/build.py
python -B -m unittest discover -s RedMagicCnGms/tests -v
.\tests\Check-HeyGoogle.tests.ps1
.\tests\Disable-RedMagicTestModules.tests.ps1
```

两组 KernelSU 测试还支持 Linux 隔离环境。依赖和可选输入见各模块的 README。接口匹配、模拟测试和隔离挂载不能代替手机首次重启验收。建议检查 Google 绑定、桌面和锁屏浮窗、魔姬自身入口、亮屏语音响应以及两个模块的启动记录。

提交问题时请只提供必要的固件版本和已脱敏的报错。请勿上传 ADB 地址、设备备份、账号数据、签名私钥或第三方应用安装包。
