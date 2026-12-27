# 离线提取 Velvet.apk

此工具只读本地文件，适用于 NX809J 国际版 EA 11.0.12MR2。请使用自己有权使用的固件或已有完整安装包。无需连接手机、刷写分区或执行 ZIP 内的脚本。提取物仅供本地使用，请勿提交到 Git 或作为公开附件。

需要 Python 3.11 或更高版本。在仓库根目录执行，按实际路径替换示例中的源和目标。输出目录应已存在，文件名建议为 `Velvet.apk`。为防止覆盖，目标文件已存在时直接退出。

## 从原厂镜像提取

在 Linux 或 WSL 中运行。系统需要支持 `--cat` 的 `dump.erofs`，已验证 erofs-utils 1.8.6。可用 `dump.erofs --help` 检查，也可在命令末尾加 `--dump-erofs /path/to/dump.erofs` 指定可信的本地工具。

以下两条命令按手头的源文件选一条。第一条处理原始、未稀疏化的 `super.img`。第二条处理已经提取的 `product_a.erofs`。

~~~bash
python3 -B RedMagicHeyGoogle/tools/extract_velvet.py "$HOME/firmware/super.img" "$HOME/Velvet.apk"
python3 -B RedMagicHeyGoogle/tools/extract_velvet.py "$HOME/firmware/product_a.erofs" "$HOME/Velvet.apk"
~~~

- Windows 下可在 WSL 终端进入仓库根目录。镜像位于 Windows 盘符时可直接使用 WSL 对应挂载路径。输出位置需支持硬链接，优先选 WSL 主目录。
- 原始 `super.img` 大小应为 19,327,352,832 字节。工具先核对逻辑分区元数据和已审核的布局，再将 `product_a` 重组到系统匿名临时文件，需要约 2.3 GB 临时空间。可通过 `TMPDIR` 选择临时目录。
- 两种输入都要验证整个 `product_a` 的大小和 SHA-256。工具只提取分区内的 `/priv-app/Velvet/Velvet.apk`。稀疏镜像、其他版本和重新打包后布局不同的镜像会被拒绝。

## 从已有完整 ZIP 提取

Windows PowerShell 或 Linux 均可，不需要 `dump.erofs`。只读取 ZIP 中唯一的 `view/apps/Velvet/Velvet.apk`。公开发行的精简安装包不包含该文件。

~~~powershell
python -B RedMagicHeyGoogle/tools/extract_velvet.py "$HOME/firmware/RedMagic-HeyGoogle-NX809J-1.0.0-KSU.zip" "$HOME/Velvet.apk"
~~~

## 确认输出

工具复核临时文件的大小和摘要，两项都匹配才会创建最终文件。目标目录需要约 300 MB 空间。

| 校验项 | 预期值 |
|---|---|
| 文件大小 | 297,743,474 字节 |
| SHA-256 | `1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d` |

校验不通过时请检查源文件及版本，保留校验条件。安装步骤见[语音模块说明](../README.md)。
