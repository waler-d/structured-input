# 结构化输入 · Mac 测试版

[下载 StructuredInput-macOS-universal.zip](https://github.com/waler-d/structured-input/releases/download/macos-v3.1-beta.1/StructuredInput-macOS-universal.zip) · [版本记录](https://github.com/waler-d/structured-input/releases/tag/macos-v3.1-beta.1)

适用于 macOS 13 及以上的 Apple Silicon 和 Intel Mac。应用使用 Swift、AppKit 和系统 WebKit，与 Windows 版共用仓库根目录的 `ui.html`。使用时无需安装 Python。

## 第一次打开

1. 解压，把 `StructuredInput.app` 拖到“应用程序”，再双击打开。运行时使用屏幕顶部的菜单栏图标。
2. 测试版使用本地临时签名，没有 Apple Developer ID 签名或公证。若 macOS 提示无法验证开发者，请先核对仓库和发布页的 SHA-256。仅在确认来源可信后参照 [Apple 的打开说明](https://support.apple.com/zh-cn/102445) 操作，也可以按下文自行编译。
3. 想自动粘贴时，在“系统设置 → 隐私与安全性 → 辅助功能”中添加并允许“结构化输入”。该权限允许应用控制其他应用，请按需授权。若更新后无法连接，可在此处重新添加新版本。
4. 打开 Claude、Codex 或 Antigravity 桌面版，先点击要输入的聊天框，再按 `⌥⌘M`。检查浮窗左上角显示的应用名称。建议首次先用没有敏感内容的草稿试用。

无需辅助功能权限也能从菜单栏打开独立编辑器，用 `⇧⌘C` 复制整理后的文字，再手动粘贴。复制文字不包含图片附件。

## 快捷键

| 操作 | 快捷键 |
|---|---|
| 唤出、收起浮窗 | ⌥⌘M |
| 记住浮窗位置（鼠标放在目标输入框上） | ⌥⌘K |
| 同级、子级、主题内换行 | Return、Tab、⇧Return |
| 复制、剪切、粘贴主题或图片 | ⌘C、⌘X、⌘V |
| 截取选区到剪贴板 | ⌃⇧⌘4 |
| 保存 Markdown 及其图片 | ⌘S |
| 复制转换后的文字 | ⇧⌘C |
| 贴到目标聊天框并按回车 | ⌘Return |
| 结束编辑、收起浮窗 | Esc |
| 退出应用 | ⇧⌥⌘Q |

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
