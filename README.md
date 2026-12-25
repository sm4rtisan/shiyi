# 拾遗

专用 Mac 剪贴板历史工具。打开后直接显示历史记录，可搜索和按类型筛选，左侧选择，右侧预览。

## 功能

- 自动记录文字、图片、文件、链接、邮箱、颜色及其他格式，复制时保留原格式。
- 搜索覆盖正文、图片识别文字、文件名和来源，分开匹配。中文首字母覆盖完整字段，支持跳字（如 `hyjl` 匹配“会议安排记录”），不做完整拼音或多音字推断。置顶组优先，组内按原文、连续首字母、跳字首字母排序。超过 5 万字的文本会截取命中附近的内容预览。
- 图片识别在本机后台逐张执行，优先处理新复制和可见图片。识别完成后可以搜索图片里的文字。详情按显示尺寸加载，放大、贴屏及复制保留原图。
- 按类型筛选；列表副信息显示类型、大小、来源应用和时间。
- 详情预览：文本、图片、颜色各有专用展示。单击右侧图片打开预览，拖动窗口边缘或四角调整大小，双指捏合缩放，放大后可拖动查看。双击放大或还原，按空格或 Esc 收起。
- 置顶：记录排在列表最前，不受保留天数清理。
- 贴屏：把图片记录悬浮在屏幕上，拖动图片可移动位置，拖动边缘或四角可等比例调整大小。指针放在图片上双指捏合或张开即可缩放，蓝框表示当前选中，缩放时短暂显示比例。双击恢复初始大小，Esc 关闭选中的贴图，右键菜单可调大小与透明度。
- 删除可撤销；粘贴时可选择纯文本。
- 设置：暂停记录、保留天数、自定义呼出与删除快捷键、明暗主题、清空历史。

## 使用

构建并运行：

```sh
bash build.sh          # 生成 build/拾遗.app 与 build/shiyi-<版本>.dmg
open build/拾遗.app     # 或拖入 /Applications 安装
```

- 开机自启动（macOS 13 及以上）：将拾遗安装到「应用程序」后，在「通用设置」中开启。默认关闭。开启后，登录 Mac 时拾遗在后台运行，可从菜单栏或用快捷键呼出。
- Option + Space：呼出或收起（可在设置中自定义快捷键）；Esc：收起。
- 自动粘贴需要授予辅助功能权限；未授权时只重新复制，不会自动粘贴。
- 默认保留 30 天，可选 7 天、15 天、30 天、90 天、半年、一年。
- 单条最多 20 MB，未置顶记录合计最多 100 MB。置顶项不占用这 100 MB，也不按天清理，取消置顶后立即重新检查。跳过来源应用主动标记为敏感或临时的内容。
- 每 0.2 秒检查一次剪贴板，检查之间已被覆盖的内容无法恢复。
- 文件历史只保留文件位置，不备份文件。原文件移动或删除后无法从历史恢复。

### 面板内快捷键

面板右下角的“快捷键”按钮（或 ⌘ /）可随时查看下表。

| 分组 | 操作 | 快捷键 |
|---|---|---|
| 导航 | 选择上一条 / 下一条 | ↑ ↓ |
| 导航 | 循环切换类型 | ⇧ Tab |
| 导航 | 聚焦搜索 | ⌘ K |
| 导航 | 收起窗口 | Esc |
| 粘贴 | 粘贴选中内容 | ↵ |
| 粘贴 | 粘贴为纯文本 | ⌥ ↵ |
| 管理 | 置顶 / 取消置顶 | ⌘ P |
| 管理 | 贴屏图片 | ⇧ ⌘ P |
| 管理 | 删除选中记录 | ⌃ X（可在设置中自定义） |
| 管理 | 撤销删除 | ⌘ Z |

## 构建与发布

- 需要 macOS 12 或以上版本与 Apple Command Line Tools（`xcode-select --install`）。
- 版本号维护在仓库根目录的 `VERSION` 文件中（一行，如 `0.7.7`），构建时写入应用的 `Info.plist` 并作为 DMG 文件名的一部分。
- 签名：本机钥匙串中存在 `shiyi-dev` 代码签名证书时用它签名，否则回退为 ad-hoc 签名。用固定证书签名后，重新构建不需要重新授予辅助功能权限。
- 构建仅包含当前机器的处理器架构。Apple 芯片机器生成 arm64，Intel 机器生成 x86_64。用 `lipo -archs build/拾遗.app/Contents/MacOS/ShiyiLauncher` 查看实际结果。
- 普通分支提交和合并请求运行测试与完整编译，无需证书、无发布权限，不上传安装包。
- 推送 `v<版本>` 标签触发发布。手动运行时需先创建标签，选中与标签相同的提交并填写完整标签名。两种方式均核对 VERSION、标签及提交。发布前再次检查同名安装包，已存在时停止，不覆盖。
- 仅证书导入步骤读取 Actions Secrets 中的 `SHIYI_CERT_P12`（base64）与 `SHIYI_CERT_PASSWORD`。没有配置证书时使用临时签名，配置后缺少有效的 `shiyi-dev` 身份会终止构建。仅最后的发布任务有写权限。
- 应用标识为 `com.shiyi.launcher`。

## 运行时产生的文件

应用启动并使用后会在本机产生以下文件，全部可安全删除（删除即清空设置与历史）：

- `~/Library/Preferences/com.shiyi.launcher.plist`：历史与设置，包含以下键。
  - `clipboardItems`：历史记录。每条含内容数据、时间、来源和置顶状态。
  - `clipboardEnabled`：是否记录剪贴板。
  - `clipboardRetentionDays`：保留天数。
  - `toggleHotKey`：呼出快捷键。
  - `deleteHotKey`：删除快捷键，自定义后才出现。
  - `shiyi_theme_mode`：主题模式。
- `~/Library/Preferences/` 下的 `shiyi.*.tests.*.plist`：仅在运行 `bash test.sh` 后可能出现的小空壳文件，由系统 cfprefsd 重建，可直接删除。
- `~/Library/Caches/com.shiyi.launcher/`：系统缓存目录，由 macOS 自动管理。

贴屏状态只在内存中，不写入上述文件，应用退出后消失。

历史记录按固定字段读写，不做旧格式兼容。不要同时运行旧版本的应用，它写出的记录新版无法读取，表现为历史列表为空。

卸载应用后如需彻底清理：

```sh
rm ~/Library/Preferences/com.shiyi.launcher.plist
killall cfprefsd
```

## 目录结构

- `Sources/App/`：应用入口（`main.swift`）、主面板调度（`Launcher.swift`）、列表与搜索（`LauncherList.swift`）、开发用截图流程（`PreviewCapture.swift`，仅 `--render-preview` 参数启动时执行）
- `Sources/Core/`：历史存储（`ClipboardStore.swift`）、快捷键（`HotKey.swift`）、主题与调色板（`Theme.swift`）
- `Sources/System/`：辅助功能权限与自动粘贴（`AutoPaste.swift`）
- `Sources/UI/`：通用控件（`Appearance.swift`）、矢量图标（`Icons.swift`）、分类栏、图片预览与文字识别、快捷键面板、贴屏窗口与右键菜单（`ImagePin.swift`、`PinContextMenu.swift`）、设置窗口与快捷键录制（`SettingsShortcuts.swift`）
- `Resources/`：应用图标（`logo.svg`）与菜单栏图标（`icon.svg`）
- `Tests/`：核心逻辑单元测试
- `.github/workflows/release.yml`：打标签或手动触发的构建发布流程
- `VERSION`：版本号

## 检查

```sh
bash test.sh                       # 独立剪贴板和测试历史
bash test.sh --test-vision         # 另测系统图片识别，结果受系统语言和版本影响
bash build.sh --check              # 仅编译完整应用
bash Tests/release.sh              # 离线模拟发布检查
bash build.sh
build/拾遗.app/Contents/MacOS/ShiyiLauncher --render-preview
codesign --verify --deep --strict build/拾遗.app
hdiutil verify "build/shiyi-$(cat VERSION).dmg"
```

窗口预览需在已登录的 macOS 图形桌面运行。用 `bash Tests/Performance/run.sh` 生成独立样本并测量三轮窗口操作，用 `swift Tests/Performance/Poll.swift` 比较剪贴板检查间隔。
