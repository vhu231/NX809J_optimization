# 红魔 Gemini 助理 1.3.0

适配红魔 NX809J 国行 RedMagicOS 12.0.18（Android 17，20261215.171119）和 11.5.16（Android 16，20261020.085611）。使用 [libxposed API 102.0.0](https://github.com/libxposed/api/releases/tag/102.0.0)。安装前需要已经可用的、支持 API 102 的框架。普通 ADB 负责安装与设置，模块的运行依赖框架。无需互刷 ROM。

## 两个作用域

| LSPosed 中的名称 | 包名 | 行为 |
|---|---|---|
| 系统界面 | com.android.systemui | 开机首次解锁后，Google 同时为已选和当前活动语音服务时，交给原生语音会话处理。再次锁屏后仅允许电源键长按沿用这条路径。启动后尝试补回丢失的 Google 绑定。 |
| 魔姬助手 | com.zte.aiassistant | 拦住顶部“拖入询问魔姬”的专用接收请求和浮窗指令。 |

作用域清单只列出这两个包。不要勾选 Android 系统、桌面、相册或 Google 应用。APK 没有桌面入口、联网权限、独立服务或自启动组件。钩子随所选宿主加载，在宿主的权限范围内执行。模块不会读取拖入的图片、文字、剪贴板或屏幕内容，也不会替用户开启 Google 的屏幕上下文权限。

**公开版的包名为 `dev.nx809j.gemini`。** 公开版使用独立的签名和包名，不能覆盖其他包名的测试版。迁移时请先在 LSPosed 停用旧模块，只保留一个版本的钩子。魔姬助手可保持启用。只选系统界面时，魔姬进程完全不加载本模块。此模块不提供息屏语音检测。

本项目仅验证过上述固件。运行时按宿主类、方法和国行实现匹配，模块本身并不对其他构建号强制拒绝加载。更换固件前应停用并重新核对。迁移前请保留原版 `local/power-before.json`，避免把已经改过的设置误当原值。已正常工作的测试版可以继续使用。

### 从 1.2.0 升级

1.3.0 根据 SystemUI 实际声明的应用类注册首次解锁恢复。Android 16 使用 `SystemUIApplication`，Android 17 使用 `application.impl.SystemUIApplicationImpl`。新版本同时处理 `startAssist(Context, Bundle)` 的调用位置。未知启动类不会尝试注册恢复回调，原有按键分发独立判断。

魔姬的可选作用域仅针对 `ShowTransferStation` 和 `com.zte.ai.chat.action.window_drag_feed`。旧版和新版魔姬分别使用 `FloatService.C(Intent)` 和 `FloatService.N(Intent)`，模块先核对目标 SDK 及相应浮窗类的声明。其它动作继续进入原有方法，包括聊天、传图提问、数字人和视频。魔姬服务本身仍可发前台通知。模块不启停魔姬，也不修改它的麦克风、声纹或聊天设置。

### 安装、更新与确认

1. 选择 Google 应用为系统默认数字助理，在 Google 一侧选 Gemini。[Google 助理设置说明](https://support.google.com/gemini/answer/14554984?co=GENIE.Platform%3DAndroid&hl=zh-Hans)
2. 安装签名 APK。在 LSPosed 中启用“红魔 Gemini 助理”，选择系统界面。需要屏蔽顶部魔姬拖拽入口且魔姬仍启用时，另外选择魔姬助手。保存手头操作并重启手机，让作用域内的进程加载新代码。
3. 首次解锁后等约 30 秒，无需手动重选 Google。重新连接普通 ADB。无线调试端口可能在重启后变化。下文的 $d 是目标设备的当前 ADB 地址或序列号。电脑连着多台设备时，务必显式指定红魔。
4. 亮屏解锁并回到桌面，在本模块目录用 PowerShell 执行下面第一组命令。看到带“Ask Gemini”或相应本地化提示的 Gemini 浮窗后，再运行 Enable。已配置且长按正常的设备无需重复设置。

~~~powershell
$d = '替换成当前的红魔 ADB 地址'
.\tools\power.ps1 -Device $d -Action Status
adb -s $d shell input keyevent KEYCODE_ASSIST
~~~

~~~powershell
.\tools\power.ps1 -Device $d -Action Enable
~~~

Enable 会核对 Google 服务、语音会话已显示、前台确为 Gemini FloatyActivity，并在 local/power-before.json 备份三项原值后再写入。它把全局超长按设为 1 以保留电源菜单，长按设为 5，然后把当前主用户的 voice_assistant_powerkey_control_halo 设为 0。全局两个值对整台手机生效。修改后会回读实际策略。发现部分失败则尝试按备份恢复，连接中断时可在重连后使用 Restore。

### 怎么判断成功

- 在桌面或普通应用中长按电源键约半秒，检查弹出的是 Gemini 助理浮窗。Google 语音搜索、Gemini 全屏聊天和魔姬浮窗均不算通过。
- 本次开机首次解锁之后，重新锁屏，点亮屏幕并避开人脸解锁，长按电源键。正常情况下由 Android 和 Google 处理。面向私人数据的操作仍可能要求解锁。可单独检查 [Gemini 的锁屏选项](https://support.google.com/gemini/answer/14576209?hl=zh-Hans)。不必打开免解锁通话或发消息。
- 选择了魔姬助手作用域时，顶部应不再出现“拖入询问魔姬”。原生应用的复制、保存和拖拽由原有应用控制。模块不修改“超级拖拽”总开关、AI 侧边栏、灵动岛或系统触摸参数。
- 语音服务正常时，Status 应列出 Google 的 GsaVoiceInteractionService，且有 mBound=true。若浮窗已打开，可在 dumpsys voiceinteraction 看到 mShown=true。

### 为什么关掉“超级拖拽”也会隐藏魔姬

在原先核对的 11.5.16 国行系统中，“超级拖拽”是上游总开关。关闭后，系统的拖拽配置服务直接返回 `per_app_enabled=0`，这条路径上的应用分项设置暂时不起作用。系统不再从这条路径向魔姬发送拖拽内容，所以顶部的“拖入询问魔姬”也会消失。这个设置可能同时影响其他依赖“超级拖拽”的接收入口。

如果希望整个“超级拖拽”保持关闭，可直接保留当前设置。若日后希望使用其他接收入口，可以保留魔姬助手作用域，再从系统设置中自行开启“超级拖拽”。模块只在魔姬进程中拦截 `ShowTransferStation` 请求和 `com.zte.ai.chat.action.window_drag_feed` 指令。总开关关闭时看不到顶部入口，无法据此判断这两处拦截是否已单独生效。

## 恢复机制与边界

系统界面启动后，若主用户尚未解锁，先等待解锁通知。随后约在第 1.2、8、30 秒检查。只有设备初始化完成、角色及助理组件都仍指向 Google、语音交互字段为空且查询到可用的 Google 服务时才补回原组件，写前会复查。模块不会更改默认角色、覆盖其他语音服务、写入语音识别服务或一直轮询。已经切到其他助理的用户沿用系统行为。锁屏、圈选搜索和其他系统策略仍由系统决定。

1.3.0 保留首次解锁保护。屏幕再次锁定时，只有系统传来的 `mfv_type=command_queue` 和整数 `invocation_type=6` 同时匹配，才把电源键长按交给 SystemUI。锁屏快捷图标、Home 长按和导航手势不在这个例外中。模块不修改锁屏状态、语音识别、声纹、屏幕内容权限或系统身份校验。系统会把实际的亮屏、锁屏和认证状态交给语音服务。此模块不能赋予手机息屏热词检测能力。

此前 1.1.0 在锁屏时会交回原厂路径，若魔姬已经停用，锁屏长按可能没有反应。1.2.0 修复了这一点。

若某次重启后 Google 角色保留、语音服务丢失，可在普通 ADB 下手动运行以下脚本。它只修复已核实的空绑定场景，执行后检查服务连接。如果确认未能连接，且角色、用户与本次写入都没有变化，才尝试恢复原来的空值。

~~~powershell
.\tools\repair.ps1 -Device $d
~~~

## 回退

若曾自行停用魔姬助手，停用 LSPosed 模块不会一并撤销这个状态。仅当魔姬此前是系统默认状态且需要恢复时，确认目标设备和主用户 0 后执行下列命令。恢复后魔姬自己的入口和语音行为可能重新出现。

~~~powershell
adb -s $d shell pm default-state --user 0 com.zte.aiassistant
~~~

恢复电源键可用下面的命令。它保持数字助理选择，备份中为 null 的项用 delete 还原，跳过后来独立改过的值。请保留设备对应的 local/power-before.json，仅在同机、同一构建使用。跨 OTA 不可直接套用旧固件备份。

~~~powershell
.\tools\power.ps1 -Device $d -Action Restore
~~~

要完全停用模块，可在 LSPosed 中停用后重启手机。若只需撤销对顶部入口的拦截，可移除魔姬助手作用域并重新加载该进程。入口是否出现还取决于魔姬自身是否启用以及系统的拖拽设置。

## 本地构建与检查

Windows 上使用 PowerShell 7.2+、JDK 17、Python 3.11+、Android SDK Build Tools 36.0.0，另装 SDK 平台 36、37.0 或 35 之一。在本模块目录执行。

~~~powershell
.\build.ps1
.\tests\power.tests.ps1
.\tests\repair.tests.ps1
python -B -m unittest discover -s tests -p test_compat.py -v
~~~

构建从 Maven Central 取得固定版本的编译依赖，校验 SHA-256，执行 JVM 测试、签名、对齐检查和 APK 审计。输出位于 dist。构建使用当前 Windows 账户的本机专用签名保管目录 ~/.android/nx809j-optimization-release，其他电脑重建的 APK 会使用不同签名，无法直接覆盖本机签名版本。源码包不包含证书私钥、设备备份、手机截图或厂商应用。

可对本地 SystemUI_MFV.apk 和 HaloBaseApp_Baidu.apk 分别运行 tools/check_systemui.py 和 tools/check_magic.py 核对 DEX 声明。固件或魔姬版本改变后，应复核入口、签名和实际行为。接口匹配及模拟测试无法代替实机验收。
