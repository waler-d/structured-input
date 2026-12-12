# 结构化输入 · macOS 框选定位版

[下载 StructuredInput-macOS-arm64-calibration.zip](https://github.com/waler-d/structured-input/raw/refs/heads/main/downloads/StructuredInput-macOS-arm64-calibration.zip)

适用于 macOS 13 及以上的 Apple Silicon Mac。无需安装 Python。Intel 用户可按文末说明从源码构建通用版。

[发布说明与 SHA-256](../downloads/README.md)

## 第一次打开

1. 解压，把 `StructuredInput.app` 拖到“应用程序”，再双击打开。运行时使用屏幕顶部的菜单栏图标。
2. 测试版使用本地临时签名，没有 Apple Developer ID 签名或公证。若 macOS 提示无法验证开发者，请先核对仓库和发布页的 SHA-256。仅在确认来源可信后参照 [Apple 的打开说明](https://support.apple.com/zh-cn/102445) 操作，也可以按下文自行编译。
3. 自动定位和自动粘贴需要在“系统设置 → 隐私与安全性 → 辅助功能”中添加并允许正在使用的应用。该权限允许应用控制其他应用。重新编译后若签名变化，请移除旧条目并添加当前版本。

## 首次定位

**首次使用请先定位，再打开浮窗。**

1. 打开聊天窗口，按 `⌥⌘K`（Option + Command + K），用鼠标拖框选中整个聊天输入框，松开鼠标保存位置。
2. 点击聊天输入框，按 `⌥⌘M` 唤出浮窗。以后在相同布局下直接按 `⌥⌘M` 即可。
3. 如果切换侧栏或调整布局后出现偏移，重新按 `⌥⌘K` 框选。框选时按 `Esc` 取消，按 `Delete` 清除已保存的位置。

无需辅助功能权限也能从菜单栏打开独立编辑器，用 `⇧⌘C` 复制整理后的文字，再手动粘贴。复制文字不包含图片附件。

## 快捷键

| 操作 | 快捷键 |
|---|---|
| 唤出、收起浮窗 | ⌥⌘M |
| 框选备用输入区域（Esc 取消，Delete 清除） | ⌥⌘K |
| 同级、子级、主题内换行 | Return、Tab、⇧Return |
| 复制、剪切、粘贴主题或图片 | ⌘C、⌘X、⌘V |
| 截取选区到剪贴板 | ⌃⇧⌘4 |
| 保存 Markdown 及其图片 | ⌘S |
| 复制转换后的文字 | ⇧⌘C |
| 贴到目标聊天框并按回车 | ⌘Return |
| 结束编辑、收起浮窗 | Esc |
| 退出应用 | ⇧⌥⌘Q |

按热键时，程序优先查找可编辑控件，必要时根据焦点或鼠标所在的容器估算位置。自动定位失败时使用框选区域。连接到聊天窗口时，框选区域跟随窗口移动。独立模式下按屏幕保存框选区域。

可拖动顶栏移动浮窗，拖动边缘改大小，双击顶栏回到输入框附近。编辑时可在“更多”里预览文本、插入模板、打开文件夹或设置登录时启动。

## 自动粘贴的限制

- 目标应用需要通过 macOS 辅助功能公开正在编辑的文本框。某些版本或自绘编辑器可能无法识别。若无法确认原窗口和焦点，自动粘贴会停止，导图保留。校准只调整位置。
- 自动发送会依次粘贴图片和文字并模拟回车。无法确认对方是否完成附件上传或成功发送。中途切换窗口、按住修饰键或改写剪贴板可能导致中断，请先检查目标框以免重复发送。
- 如需粘贴后手动确认，打开“更多 → 打开设置文件”，将 `auto_send` 与 `stay_after_send` 都改为 `false`，退出并重启。附件较多时可增大 `image_paste_delay` 和 `image_send_wait`。
- 此版使用固定热键，未提供 Windows 的桌面快捷方式、自动唤出和定期清理截图。可把应用拖到程序坞。

## 本地数据与构建

菜单栏 → 打开数据文件夹，可查看 `~/Library/Application Support/StructuredInput/` 下的配置、草稿、截图、保存的导图和发送历史。发送历史记录的是交给目标应用的内容。截图和历史可能包含私人信息，按需手动清理。

在已安装 Xcode 开发工具的 Mac 上，从仓库根目录执行以下命令。自测会在独立的临时目录运行，不会向聊天软件发送内容。

```sh
bash macos/build.sh
build/macos/StructuredInput.app/Contents/MacOS/StructuredInput --self-test
```

压缩包位于 `dist/StructuredInput-macOS-universal.zip`。
