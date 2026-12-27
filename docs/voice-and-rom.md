# 国行和国际版的 Gemini 助理差异

适用于红魔 NX809J 国行 RedMagicOS 11.5.16，Android 16，构建 `20261020.085611`。这里比较不同固件的分发逻辑和预装组件。下列两份完整清单均来自较早的固件，不能把它们的每项差异直接归因于销售地区。

## 先判断需要解决哪一层

| 现象 | 核查顺序 |
|---|---|
| 能在 Gemini 内聊天，长按电源键却进入魔姬 | 先选择 Google 为默认数字助理，再检查当前活动语音服务和 SystemUI 的按键分发。详见 [Gemini 助理模块](../RedMagicGemini/README.md) |
| 重启后默认角色仍在，助理没有响应 | 首次解锁后核对语音交互服务。绑定修复只针对原选择仍指向 Google 且语音交互字段为空的场景 |
| Voice Match 提示设备不适用 | 分别检查低内存分类、普通录音权限和专用热词采集权限。详见 [Hey Google 模块](../RedMagicHeyGoogle/README.md) |
| 亮屏能响应，完全息屏没有响应 | 区分软件检测和低功耗硬件识别。检查唤醒词登记、模型兼容性和实际识别会话 |
| 想调整国行 GMS 特性声明 | [独立 GMS 模块](../RedMagicCnGms/README.md)只调整两项功能声明，无法提供语音模型或接管电源键 |

## ROM 里的预装组件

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
4. 顶部「拖入询问魔姬」的接收端位于魔姬助手。关闭「超级拖拽」还会影响其他接收端。仅要处理魔姬入口时，可查看模块的魔姬助手作用域和[设置索引 B01–B03](settings.md)。

## 为什么亮屏可用，息屏仍可能失败

Google App 17.86.10 的设备资格判断包含低内存分类和 `CAPTURE_AUDIO_HOTWORD`。该权限不同于 `RECORD_AUDIO`。普通录音获准后，热词资格仍可能不满足。设备资格通过后，还需要 Voice Match、语言支持和服务正常运行。请由设备所有者自行完成声纹设置。[Google 解释 Voice Match 如何唤起 Gemini](https://support.google.com/gemini/answer/14579631?hl=zh-Hans)

在这个版本上，软件热词检测会考虑屏幕是否可交互。亮屏锁定时的语音调用与完全息屏后的检测要分开验证。项目没有加入息屏常驻软件监听，也没有调整屏幕锁、支付校验或声纹验证。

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
| `matchedAuditVersion` | 固件或 Google 应用版本变化时，原有逻辑判断需要重新核实 |
| `googleAssistantRole`、`selectedGoogleVoiceService`、`googleVoiceServiceBound` | 依次表示默认角色、已选交互组件和实际绑定状态 |
| `googleSystemApp`、`updatedSystemApp`、`activeUserApkCount` | 区分预装身份与应用更新。分包数可随应用版本变化 |
| `permissions`、`features` | 分别展示受检权限、国行 GMS 功能声明。两者均不能用于判定支付安全状态 |
| `googleHotwordServiceBound`、`softwareHotwordDetectionActive` | 服务保持绑定时，软件检测也可能处于停止状态。只能反映查询时刻 |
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
