# RedMagic Hey Google 1.0.1

此 KernelSU 模块为国行 NX809J 上已经使用的 Google 应用提供原签名预装底包和受限的语音权限配置。适用于已经可以使用 Google 和 Gemini、但 Voice Match 提示设备不适用，并且专用热词权限缺失的情况。它不安装 Google 全家桶，不接管电源键，也不提供息屏常听。

## 先检查兼容性

| 项目 | 条件 |
|---|---|
| 系统 | 国行 NX809J，RedMagicOS 11.5.16，Android 16，构建 `20261020.085611`，主用户 0 |
| 框架 | 按 KernelSU 3.3.1 的早期启动机制开发，禁止晚加载及叠加 Meta Module，保留 SELinux Enforcing 和特权权限强制检查 |
| 当前 Google 应用 | 用户安装的 `com.google.android.googlequicksearchbox`，17.86.10.ve.arm64，版本码 301855468，四个分包需逐一匹配，已允许录音 |
| 预装底包 | 自备国际版 EA 11.0.12MR2 的原签名 `Velvet.apk`，16.40.23.ve.arm64，版本码 301612602 |
| 模块 | `rm_gsa_voice`，公开发行文件 `RedMagic-HeyGoogle-NX809J-1.0.1-KSU.zip` |

安装器按文件摘要核对版本。即使版本名称相同，渠道、分辨率或分包组合不同也会拒绝。不要为通过检查而卸载 Google 更新、改写摘要或强制降级。若已经在使用同 ID 的完整测试版且功能正常，无需重复安装。

## 安装

1. 先阅读[回退与自救](../docs/recovery.md)。备份重要数据和当前 Google 应用的全部分包。已修改的系统可能影响 Google 钱包等服务，无法保证安全检查或支付功能。[Google 钱包要求](https://support.google.com/wallet/answer/12200245?hl=zh-Hans)
2. 在系统中将 Google 设为默认数字助理，确认 Gemini 正常。用[只读检查工具](../tools/Check-HeyGoogle.ps1)核对服务、应用类型和 `CAPTURE_AUDIO_HOTWORD` 权限。若该权限已授予，先查 Voice Match、语言和账号条件。
3. 按[离线提取说明](tools/README.md)从自己有权使用的原厂包或已有完整模块中取得 `Velvet.apk`。公开 ZIP 不含第三方 APK，也不联网下载。底包应为 297,743,474 字节，SHA-256 为 `1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d`。
4. 将该文件复制到手机主用户内部存储的 **`Download/NX809J-Velvet.apk`**。只复制文件，无需在 Android 中点开安装。若同名文件已存在，先确认来源。
5. 通过 KernelSU 管理器安装公开 ZIP。安装器验证手机原有的权限文件和四个分包，在模块私有目录中生成新配置并核对底包副本。文件不匹配时会报错，先停止并检查版本。不要在手机上手动运行启动脚本。
6. 安装成功后，保存工作并正常重启，首次解锁后检查系统。开机脚本只使用模块私有副本，下载目录里的文件可自行保管。由设备所有者完成 Voice Match，在亮屏、没有助理浮窗的状态下说「Hey Google」。

在仓库根目录使用 PowerShell 7.2 或更高版本，普通 ADB 连接一台 NX809J 后可运行以下只读检查。多台设备时增加 `-Device` 参数。

~~~powershell
.\tools\Check-HeyGoogle.ps1 -Hardware -AsJson
~~~

成功后应看到 Google 仍从用户更新包运行，`googleSystemApp` 和 `updatedSystemApp` 为 true，当前匹配版本的 `activeUserApkCount` 为 4，`CAPTURE_AUDIO_HOTWORD` 已获准。检测服务绑定、实际语音响应、息屏能力需分别验证。[语音与固件差异](../docs/voice-and-rom.md)

## 挂载和权限影响

启动早期在 `/product/priv-app`、其下 `Velvet` 目录及 `/product/etc/permissions/privapp-permissions-google-product.xml` 构建只读视图。系统分区原件保持不变。安装器用 [voice-policy.awk](module/voice-policy.awk) 处理已校验的原厂 XML，只改 Google 应用对应的区段，将其中 23 个原有许可改为拒绝，保留原先 1 个拒绝项。仅保留下列 4 项许可。

- `CAPTURE_AUDIO_HOTWORD`
- `MANAGE_VOICE_KEYPHRASES`
- `MANAGE_SOUND_TRIGGER`
- `SOUND_TRIGGER_RUN_IN_BATTERY_SAVER`

这四项仅描述该 XML 的许可范围。测试固件中的 Google 应用还因预装身份获得了 `MANAGE_HOTWORD_DETECTION` 和 **`WRITE_SETTINGS`（修改系统设置）**。请评估这个额外权限是否可接受。该模块不修改 Google 签名、支付校验、声纹或锁屏认证。Root 及系统挂载会带来独立的兼容风险。

## 回退

在 KernelSU 中停用 `rm_gsa_voice` 并完整重启。保留 Google 应用更新、全部分包和数据，复查版本、应用类型和权限。停止挂载无法保证每项系统授权都自动恢复。若设备无法正常启动，请按[救援文档](../docs/recovery.md)处理。模块的 `pending` 标记只能在下一次确实运行到早期脚本时尝试自停用。

## 构建与验证

在本模块目录运行以下命令，Python 3.11 或更高版本即可，打包过程不需要 ROM、APK 或网络。

~~~sh
python -B build.py
python -B -m unittest discover -s tests -v
~~~

Linux 或 WSL 中可用普通用户运行隔离测试，需要静态 BusyBox、`unshare` 和 `chroot`。第一条检查拒绝安装和启动标记等分支。第二条另需自备对应输入文件，测试实际的安装准备流程。所有文件在临时目录中使用，不连接手机。

~~~sh
python3 -B tests/run_linux.py
python3 -B tests/run_linux.py --stock /path/to/privapp-permissions-google-product.xml --velvet /path/to/Velvet.apk --splits /path/to/four-apks
~~~

完整底包版曾在目标固件上验证。公开版改为从本地读取底包和生成同摘要的权限配置，保留原来的启动挂载逻辑。公开安装器用真实输入做过隔离测试，Android 系统命令和 KernelSU 接口由测试程序模拟。未在手机上重复安装公开版。
