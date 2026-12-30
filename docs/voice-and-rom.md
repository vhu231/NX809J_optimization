# 国行和国际版的 Gemini 助理差异

以下两组国行红魔 NX809J 环境已核对助理分发逻辑和 Google 应用的热词资格判断。具体安装条件以各模块的说明和安装器检查为准。

| 国行系统 | Android | 构建 | Google 应用 |
|---|---|---|---|
| RedMagicOS 11.5.16 | 16（API 36） | `20261020.085611` | `17.86.10.ve.arm64` |
| RedMagicOS 12.0.18 | 17（API 37） | `20261215.171119` | `17.88.13.ve.arm64` |

## Android 17 实机结果

在一台 RedMagicOS 12.0.18 设备上，同时升级红魔 Gemini 助理 1.3.0、RedMagic Hey Google 1.1.0 和 Unlock CN GMS 3.9-rm2。重启并首次解锁后，Google 仍为活动语音服务，桌面和亮屏锁定时长按电源键均弹出 Gemini 助理浮窗。桌面连续两次语音唤醒成功，魔姬助手保持启用，使用魔姬自身入口并退出后也能再次语音唤醒。

两个 KernelSU 模块均完成启动，系统已移除目标 GMS 特性声明。测试没有主动清空绑定、触发拖拽或检查 Wallet，也不能据此推断息屏语音唤醒可用。

## 先判断需要解决哪一层

| 现象 | 核查顺序 |
|---|---|
| 能在 Gemini 内聊天，长按电源键却进入魔姬 | 先选择 Google 为默认数字助理，再检查当前活动语音服务和 SystemUI 的按键分发。详见 [Gemini 助理模块](../RedMagicGemini/README.md) |
| 重启后默认角色仍在，助理没有响应 | 首次解锁后核对语音交互服务。绑定修复只针对原选择仍指向 Google 且语音交互字段为空的场景 |
| Voice Match 提示设备不适用 | 分别检查低内存分类、普通录音权限和专用热词采集权限。详见 [Hey Google 模块](../RedMagicHeyGoogle/README.md) |
| 亮屏能响应，完全息屏没有响应 | 区分软件检测和低功耗硬件识别。检查唤醒词登记、模型兼容性和实际识别会话 |
| 想调整国行 GMS 特性声明 | [独立 GMS 模块](../RedMagicCnGms/README.md)只调整两项功能声明，无法提供语音模型或接管电源键 |

## ROM 里的预装组件

以下两份镜像均早于上表中的国行系统。构建日期和销售地区都不同，不能把每项差异直接归因于地区，也不能据此推断更新后手机的安装状态。

下载源码并解压后，可用浏览器本地打开[双 ROM 离线对照表](rom-comparison.html)，按包名、版本、路径或 SHA-256 搜索。页面按基础包名合并，国际版有一组同名基础 APK。查看资源覆盖和拆分包请使用[逐文件清单](rom-packages.csv)。

| 对照项 | 国行 B13MR | 国际版 EA 11.0.12MR2 |
|---|---|---|
| 基础 APK、拆分 APK、资源覆盖 APK | 295、0、289 | 256、15、300 |
| Google 应用 `com.google.android.googlequicksearchbox` | 清单未见 | 预装 Velvet 16.40.23 |
| Gemini `com.google.android.apps.bard` | 清单未见 | 预装 |
| Play 服务、Google 服务框架和 Play 商店 | 清单中均有 | 清单中均有 |
| 魔姬助手 `com.zte.aiassistant` 和中兴唤醒服务 `com.zte.voiceassist.wakeup` | 清单中均有 | 清单未见 |
| QualcommVoiceActivation 和 VoiceModel | 清单中均有 | 清单中均有 |

判断软件是否预装时要区分 Google 应用、Gemini 应用、Play 服务。手机能登录 Google 或手动打开 Gemini，无法由此推断系统助理授权已齐全。[红魔国际版 11 Pro 产品介绍](https://global.redmagic.gg/blogs/product-information/meet-redmagic-11-pro/) · [Google 设置 Gemini 的方法](https://support.google.com/gemini/answer/14554984?hl=zh-Hans)

## 电源键、锁屏与拖拽

国行系统有独立的厂商按键路径。默认数字助理角色、选中的语音交互组件和正在运行的语音服务分别决定不同阶段的行为。模块在系统界面里把符合条件的请求交给原生助理会话。验收时需要看见真正的 Gemini 叠加层。语音搜索或全屏聊天不算通过。

1. 开机后先正常解锁一次。确认已选 Google，Google 应用内也已选择 Gemini。
2. 在桌面长按电源键约半秒，核实助理浮窗。
3. 收起浮窗后重新锁定并点亮屏幕，保持未解锁状态，重复按键检查。获取个人数据时仍可能需要认证。[Google 的锁屏说明](https://support.google.com/gemini/answer/14576209?hl=zh-Hans)
4. 保留魔姬助手启用。只需要电源键和绑定恢复时，在 LSPosed 选择「系统界面」即可。若需要单独隐藏顶部「拖入询问魔姬」，再勾选「魔姬助手」。这项作用域只针对魔姬的两个拖入指令。需要恢复这个入口时，移除该作用域并重新加载进程。其他应用的拖拽行为仍受「超级拖拽」总开关和各自设置控制。参阅[设置索引 B01–B03](settings.md)。
5. 验证共存时，分别检查魔姬原有的主动打开、聊天和识屏入口。无需冻结魔姬、清除应用数据或改动「超级拖拽」总开关。

## 从 Android 16 升级到 17 后

升级可能同时影响按键和热词。先在首次解锁后运行下方的只读检查，区分以下情况。

- **Google 仍是默认助理，交互服务却为空。** Android 开机重新选取交互服务时会筛选系统应用。如果原有语音模块跳过挂载，普通用户安装的 Google 应用可能无法被自动选中。Android 17 的 SystemUI 启动类也已变更，使用旧类名的恢复钩子无法注册。不能据此判定魔姬清空了绑定。
- **显式恢复绑定后可以长按唤起，Hey Google 仍然不可用。** 在 12.0.18 上保留 Google 助理角色、补回原交互服务后，已实测桌面和亮屏锁定时长按均可显示 Gemini 浮窗。这一步不会补授热词权限，也不能证明下次启动会自动恢复。
- **模块管理器显示已启用，但系统仍保留原厂声明。** 旧版两份 KernelSU 模块在新固件上可能记录 `skipped_firmware`。请核对对应版本和分包，再查看[独立 GMS](../RedMagicCnGms/README.md)与[语音模块](../RedMagicHeyGoogle/README.md)的适配说明。不要删掉版本检查或将旧系统整份权限 XML 直接覆盖到新系统。

## 为什么亮屏可用，息屏仍可能失败

Google 应用 17.86.10 和 17.88.13 都会先检查低内存分类，再查询自身的 `CAPTURE_AUDIO_HOTWORD` 权限。普通录音权限 `RECORD_AUDIO` 获准后，热词资格仍可能不满足。设备资格通过后，还需要 Voice Match、语言支持和服务正常运行。请由设备所有者自行完成声纹设置。[Google 解释 Voice Match 如何唤起 Gemini](https://support.google.com/gemini/answer/14579631?hl=zh-Hans)

在 17.86.10 上，软件热词检测会考虑屏幕是否可交互。亮屏锁定时的语音调用与完全息屏后的检测要分开验证。项目没有加入息屏常驻软件监听，也没有调整屏幕锁、支付校验或声纹验证。

Android 的低功耗热词识别需要厂商硬件、适配模型和识别会话共同工作。框架会查询提供 `com.android.intent.action.MANAGE_VOICE_KEYPHRASES` 的服务，并解析 `android.voice_enrollment` 元数据。仅申请同名管理权限无法提供登记服务。应用与底层还要匹配模型格式，成功加载并开始识别。[Android Sound Trigger 架构](https://source.android.com/docs/core/audio/sound-trigger) · [AOSP 语音交互服务的词条和语言判断](https://android.googlesource.com/platform/frameworks/base/+/515e89f909b17e5befdcac128614264172b899df/core/java/android/service/voice/VoiceInteractionService.java#976)

- 两份本地 ROM 的 APK 清单合计 1,155 项。逐项核对 AndroidManifest.xml，均未检出上述登记动作或元数据。范围不含清单之外的 APEX 内嵌应用、另装软件或后续在线更新。
- 两版都有高通热词通路和相关音频插件。高通参考应用虽有自己的登记服务，仍缺少上述 Android 登记声明。声学配置引用了某个库也不等于该库缺失或硬件识别已经启动。
- 另按目录和候选用途抽查[红魔官网两份更新](https://help.redmagic.gg/hc/en-us/articles/59591179922073-REDMAGIC-11-Pro)。UN 11.0.19MR2 检查 21 份清单，EEA 11.0.19 检查 11 份，均未检出目标登记声明。两组包含相同应用，未覆盖整包。
- 欧版用户也报告了[完全息屏后无法唤醒](https://www.reddit.com/r/RedMagic/comments/1qfcf1n/comment/o04edvp/)。[另一名机主转述的客服答复](https://www.reddit.com/r/RedMagic/comments/1r9v233/comment/o6ykrds/)提及相同限制。这些是社区报告，不能代替厂商对所有版本的承诺。

上述证据不足以确认某个设置就能开启原厂息屏热词，无法证明芯片永久不支持。若后续固件或 Google 更新引入了不同路径，请重新验证。没有可靠依据通过移植其他设备的模型、修改硬件标识或继续停用厂商服务来实现这一功能。

## 只读复查

电脑安装 PowerShell 7.2 或更高版本和 Android 平台工具。在仓库根目录运行下列任一命令。只连接一台已授权的 NX809J 时可省略设备标识，多台设备时使用 `-Device` 指定。脚本仅在普通 ADB shell、主用户环境运行，不调用 Root、不打开应用、不发按键、不读取声纹或录音。

~~~powershell
.\tools\Check-HeyGoogle.ps1
.\tools\Check-HeyGoogle.ps1 -Hardware -AsJson
~~~

| 字段 | 如何判断 |
|---|---|
| `matchedAuditVersion` | 仅当 `domesticFirmware` 为真，且 `sdk`、`build` 和 `googleApp` 同时匹配上表同一行时为真。不能代替安装器的文件摘要检查 |
| `googleAssistantRole`、`selectedGoogleAssistant` | Google 是否持有默认助理角色，以及系统的 `assistant` 字段是否指向目标语音组件 |
| `voiceServiceSelectionEmpty`、`selectedGoogleVoiceService`、`googleVoiceServiceBound` | 交互服务字段是否为空或缺失、是否已选 Google，以及是否已实际绑定。已选其他服务时不要覆盖 |
| `magicAssistantEnabled` | 只读查询主用户下的魔姬助手主包是否启用。不能据此判断 LSPosed 作用域或魔姬各入口是否正常 |
| `googleSystemApp`、`updatedSystemApp`、`activeUserApkCount` | 区分预装身份与应用更新。分包数可随应用版本变化 |
| `permissions`、`features` | 分别展示受检权限、国行 GMS 功能声明。两者均不能用于判定支付安全状态 |
| `googleHotwordServiceBound`、`softwareHotwordDetectionActive` | 明确无热词连接时前者为 `false`。检测状态未知时后者为 `null`。即使服务保持绑定，软件检测也可能处于停止状态。只反映查询时刻 |
| `hardware.wakefulness`、`hardware.googleDetectorTypes` | 按亮屏、息屏分别读取。`trusted_hotword_software` 表示软件路径，未识别的类型不做猜测 |
| `hardware.supportedModelArch` | 高通主模块报告的模型架构字段。空字符串表示字段存在但值为空，`null` 表示没有取得可判定的结果 |
| `hardware.enrollmentServiceCandidates` | 仅为系统查询到的候选数。非零时还需检查具体词条、语言和模型 |
| `hardware.googleReportedNoEnrollmentApp` | 仅在 Google 服务明确报告缺少登记应用时为真。未见报错不能证明登记成功 |

脚本不导出硬件模型或验证真实识别事件。最终验收仍需要在手机完全息屏、没有按键或配对设备代答的情况下，用本人声音实际触发 Gemini。比较耗电时应控制屏幕亮度、刷新率、网络及负载，仅凭检测状态不能估算耗电百分比。

诊断结果可能包含固件、应用版本和平台信息。公开提问时只描述相关结论，不要上传完整系统日志或设备列表。需要撤销改动时参阅[回退与救援](recovery.md)。

维护者可用模拟数据执行离线测试。

~~~powershell
.\tests\Check-HeyGoogle.tests.ps1
~~~
