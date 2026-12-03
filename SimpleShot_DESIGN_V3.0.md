# SimpleShot — macOS 原生极简截图工具

**开发设计文档 V3.0 · 2026-12-03**  
状态：开发基线（取代 V1.0、V2.0 及其补充说明）  
项目名称暂定 SimpleShot；个人本地使用，无付费开发者账号。

## 1. 产品定义

Snipaste 式原位截图交互 + macOS 原生实况文本 + 极简标注。用户按快捷键，框选区域，选区保持原始亮度、外围变暗，选区旁直接显示工具栏；无需贴图或打开独立编辑器即可添加文字、箭头、矩形，以及识别、拖选、复制截图中的中英文。默认不生成图片文件，复制或取消后立即退出截图模式。

设计优先级：正确性与稳定性 > 响应速度和交互流畅度 > 操作效率 > macOS 原生体验 > 代码简洁性 > 技术新颖程度。

### 1.1 首版范围

| 功能 | 优先级 |
|---|---|
| 全局快捷键及冲突处理、菜单栏入口 | P0 |
| 静态区域截图、外围遮罩、选区拖动及缩放、像素尺寸 | P0 |
| 原位浮动工具栏、矩形、箭头、文字、颜色、撤销/重做 | P0 |
| 中英文 OCR 全文复制、原位拖选文字复制 | P0 |
| 图片剪贴板输出、手动 PNG 保存、取消 | P0 |
| Retina、多显示器独立选区、权限处理 | P0 |
| 现代原生设置窗口、持久化快捷键与偏好 | P0 |
| App 图标、菜单栏模板图标、GitHub CI / Release / 手动更新 | P0 |
| 登录时启动 | P1 |

不做滚动截图、录屏、GIF、贴图、截图历史、云同步、AI 分析、图片美化、账号、广告、应用内后台自动更新服务、插件、跨平台支持。无需数据库、后端、WebView。未经明确要求不扩大范围。

## 2. 技术基线

截至文档日期，Apple 英文 Xcode 支持列表显示 Xcode 27.2 正式版，27.3 beta 2 为测试版；Xcode 27 系列采用 Swift 6.4。开发时以本机可用的最新正式版及官方支持列表为准，不使用 beta/RC。建议最低部署版本 macOS 26.0（支持现代 UI 材质），若个人 Mac 已运行更新正式版，可提高至其版本；实际系统及芯片尚未确认。Xcode 的宿主系统要求与部署目标不同，27.2 要求 macOS Tahoe 26.6 或以上。

| 模块 | 选型 |
|---|---|
| 工具链 | Xcode 27.2 / Swift 6.4 / macOS SDK 27.2，Swift 6 language mode |
| 生命周期、菜单栏、设置 | SwiftUI App / MenuBarExtra / Settings |
| 截图窗口及精确鼠标交互 | AppKit NSWindow、NSView，必要时 NSHostingView |
| 状态 | Observation、@Observable、@MainActor |
| 并发 | Swift Concurrency、结构化任务、取消与严格并发检查 |
| 捕获 | ScreenCaptureKit / SCScreenshotManager |
| 遮罩与绘制 | Core Animation / Core Graphics / 原生文本排版 |
| OCR | Vision RecognizeTextRequest（现代 Swift API） |
| 文字交互 | VisionKit ImageAnalyzer / ImageAnalysisOverlayView |
| 全局快捷键 | 独立 HotkeyManager；优先验证受支持的公开系统接口 |
| 输出 | NSPasteboard / ImageIO / UniformTypeIdentifiers / NSSavePanel |
| 配置 | UserDefaults / AppStorage |
| 登录启动（可选） | SMAppService |
| 测试与性能 | Swift Testing / XCTest / Instruments / OSSignposter |

采用 Apple Silicon 优先策略，不默认承诺 Intel 支持；若实际目标 Mac 为 Intel，重新验证硬件及 Live Text 支持。零第三方依赖为默认约束。

禁止使用 Electron、Tauri、Qt、Flutter、Objective-C 新业务代码、Storyboard/XIB、私有 API、已弃用截图接口（CGDisplayCreateImage、CGWindowListCreateImage）、旧登录项 API、第三方 OCR 服务、无必要的数据库或响应式库。AppKit、Core Graphics 仍是受支持的原生技术，不因历史久而排斥。全局快捷键没有等价的 SwiftUI 全局注册能力时，可使用仍可用的 RegisterEventHotKey，隔离在唯一适配器中；这属于明确例外，不用广泛键盘监听来换取表面上的现代化。须在目标 SDK 中验证接口可用性。

## 3. 用户交互

### 3.1 截图流程

1. 默认 F1 启动（可录制任意受支持组合；冲突提示，不静默覆盖）。
2. 在内存中获取静态屏幕快照，完成后显示无边框遮罩窗口。
3. 鼠标十字光标框选；外围黑色遮罩默认 45%，选区保持原亮度。
4. 释放鼠标后显示 8 个缩放控制点、实际像素尺寸及底部工具栏。
5. 可移动选区、调整大小，或切换至标注/OCR 模式。
6. Enter 复制合成图像并退出；Esc 取消；⌘S 手动保存。

最小有效选区为 5×5 逻辑点，约束到当前显示器。截图期间冻结背景，不捕获自己的工具栏。选区创建后默认处于选择模式；首次提交标注后锁定尺寸和位置，撤销全部标注后解锁（首版简化决策）。

### 3.2 极简工具栏

```
┌──────────────────────────────────────────┐
│             选区：原始亮度                │
│        矩形 / 箭头 / 文字 / OCR 高亮      │
└──────────────────────────────────────────┘
       [□] [↗] [T] [↶] [OCR] | [保存] [×] [✓]
```

外围显示半透明阴影。工具栏优先右对齐选区底部；下方不足则置于上方，再不足则置于选区内部边缘；始终限制在显示器可见范围。工具按钮使用 SF Symbols、原生提示文本与选中状态。颜色、线宽、字号仅在对应标注模式下出现，不占常驻空间。OCR 模式内显示明确的「复制全文」入口，避免依赖隐藏快捷键。复制图片与完成合并为一个按钮。

| 快捷键 | 行为 |
|---|---|
| F1（可修改） | 启动截图 |
| R / A / T | 矩形 / 箭头 / 文字 |
| V | 返回选区模式 |
| O | OCR 文字选择 |
| Shift+C | OCR 全文复制 |
| ⌘C | OCR 模式复制已选文字；其他模式复制图像并结束 |
| ⌘Z / ⌘Shift+Z | 撤销 / 重做 |
| ⌘S | 保存 PNG |
| Enter | 复制图片并完成 |
| Esc | 退出文字编辑或 OCR 模式；再次按下取消截图 |

文字输入和中文输入法组合期间，普通字母、Enter、Esc、复制及撤销优先由输入控件处理，不得抢占输入。OCR 无选中文字时 ⌘C 不自动覆盖剪贴板，可提示使用全文复制。

### 3.3 OCR 行为

- 原位选择：点 OCR 后，对原始选区进行 VisionKit 分析并覆盖 Live Text 交互层，允许鼠标拖选、双击选词（以系统实际行为为准）、⌘C 复制；保留截图界面，可反复选择。
- 全文复制：Vision 异步识别整个选区，复制非空结果并提示成功，保留截图界面。
- 默认中英文混合识别；支持简体、繁体、英文，运行时检查支持语言。普通文本启用语言纠正，代码场景可关闭。
- 原始截图而非标注后图片作为 OCR 输入；不识别用户新增标注。OCR 模式可暂时隐藏标注层，退出后恢复。
- OCR 无结果或失败保留原剪贴板。VisionKit 不可用时降级为全文复制；该降级不能视为完整满足原位选择需求。

## 4. 配置主界面

使用 SwiftUI 原生 Settings 场景，建议窗口约 680×460 pt，可随系统字体和内容调整。不设计仪表盘、营销卡片或独立首页。以系统设置风格的紧凑侧栏或原生分栏导航实现，优先选择当前 SDK 推荐的原生导航方式。

| 页面 | 控件 |
|---|---|
| 通用 | 快捷键录制、权限状态与前往系统设置、登录启动（P1） |
| 截图 | 遮罩透明度、显示像素尺寸 |
| 标注 | 默认颜色、线宽、字号 |
| 文字识别 | 语言偏好、语言纠正、复制后保留选区 |
| 关于 | 版本、构建号、简短本地隐私说明、打开 GitHub Releases 检查更新 |

默认值：F1；遮罩 45%；显示尺寸；系统红色、2 pt 线宽、16 pt 字号；中英文混合；OCR 后保留选区；登录启动关闭（用户主动开启）；无提示音。

设计要求：SF Pro 系统字体、SF Symbols、系统语义色及强调色、自动浅深色、系统辅助功能（VoiceOver 标签、键盘焦点、减少动态效果、提高对比度）。使用系统原生 Liquid Glass 材质于适合的导航与工具控件；截图工具栏保证对比度，不叠加复杂透明效果。设置即时生效，不设应用按钮；快捷键注册失败时保留旧配置。默认不显示 Dock 图标，菜单栏使用模板图标。中文为首选语言，String Catalog 支持英文。菜单仅包含截图、设置、退出，其他信息进入设置窗口。

## 5. 工程结构

采用按功能组织的单一应用工程，不引入复杂 Clean Architecture、Repository、DI 容器或提前拆 Swift Package。

```text
SimpleShot/
  App/          SimpleShotApp.swift, AppController.swift
  Capture/      CaptureService.swift, CaptureSession.swift,
                CaptureWindow.swift, SelectionView.swift,
                CaptureToolbar.swift, CoordinateConverter.swift
  Annotation/   Annotation.swift, AnnotationCanvas.swift,
                AnnotationRenderer.swift
  OCR/          OCRService.swift, LiveTextOverlay.swift
  Settings/     SettingsView.swift, AppSettings.swift,
                ShortcutRecorder.swift
  System/       HotkeyManager.swift, Clipboard.swift,
                PermissionManager.swift, ImageExporter.swift
  Resources/    Assets.xcassets, AppIcon.icon（或 AppIcon.appiconset）,
                Localizable.xcstrings
  Tests/        CoordinateTests.swift, AnnotationTests.swift,
                CaptureSessionTests.swift
  Design/       AppIcon/（设计源文件及预览）
  scripts/      package.sh, update.sh（可选）
  .github/workflows/  ci.yml, release.yml
  DESIGN.md, README.md
```

AppController 管理菜单与单会话入口。CaptureSession 作为 @MainActor @Observable 对象持有选区、当前工具、标注及任务引用。CaptureService 获取不可变快照；OCRService 执行异步识别；LiveTextOverlay 负责系统交互与焦点。渲染器无 UI 状态，便于测试。仅在确有共享需求时抽象接口。跨隔离域传输遵循 SDK 的 Sendable 约束，不用未经审查的 @unchecked Sendable 绕过检查。

## 6. 捕获、坐标及渲染

- 从 SCShareableContent 获取显示器，按 display ID 与 NSScreen 匹配，创建 SCContentFilter 和 SCStreamConfiguration，设置原始物理像素尺寸与不显示鼠标。优先 SCScreenshotManager 的稳定静态捕获方法。
- 每个显示器保存独立 DisplaySnapshot（ID、逻辑 frame、像素宽高、CGImage）；并行捕获需要的屏幕但限制任务数量。捕获完毕才展示遮罩，避免截到本程序。
- 截图窗口支持成为 key window、接收鼠标与快捷键；验证全屏 Space、菜单栏应用激活、退出后恢复原应用焦点。不得任意覆盖系统安全界面。
- 支持各显示器内独立截图，首版不跨屏拼接；开始拖选后锁定目标显示器。显示器布局或分辨率变化时安全取消本次会话。
- 视图使用左上原点 flipped 坐标。全局坐标先转换为显示器局部坐标，再转换到截图像素坐标。不要硬编码 2× Retina 倍率。

```text
sx = image.width / view.bounds.width
sy = image.height / view.bounds.height
x0 = floor(selection.minX * sx)
y0 = floor(selection.minY * sy)
x1 = ceil(selection.maxX * sx)
y1 = ceil(selection.maxY * sy)
pixelRect = CGRect(x0, y0, x1-x0, y1-y0) ∩ imageBounds
```

无效或空矩形拒绝裁剪；验证 CGImage 裁剪方向及屏幕旋转。所有标注保存为选区局部逻辑坐标，导出时使用同一映射；文本渲染保持正向。选择边界、工具栏及 OCR 高亮不进入输出图像。

遮罩使用图层或偶奇填充路径，鼠标移动仅更新变化图层，不重新捕获、不重复裁剪整屏、不编码 PNG。原始 CGImage 不变，最终输出时合成矢量标注。无需自行开发 Metal 渲染引擎。

## 7. 标注

使用值类型枚举表达不同标注：rectangle(rect, style)、arrow(start, end, style)、text(position, string, style)，统一 UUID。样式含语义色/可持久化 RGBA、逻辑线宽、字体尺寸。矩形无填充；箭头在拖动时实时预览；文字使用原生 NSTextView 或 NSTextField，支持中文输入法及多行文字。文字提交后进入矢量历史。预览与导出共享几何及绘制规则。

撤销/重做采用小型历史栈或 UndoManager；一次完整手势产生一条记录，重做栈在新操作后清空。无标注时禁用撤销按钮。首版不支持复杂形状编辑、富文本或图层管理。

## 8. OCR 实现

Vision 使用现代 RecognizeTextRequest，异步 perform；配置 accurate、支持的 Locale.Language 列表与语言纠正，优先检查请求版本支持语言。结果模型包括全文、置信度、归一化文字框；注意 Vision 坐标系与视图 Y 轴方向不同。对一般单栏文本按阅读顺序组织结果；不承诺还原表格或复杂双栏排版。

VisionKit 使用 ImageAnalyzer 分析选区 NSImage，仅请求 .text；将 ImageAnalysis 设置到覆盖在选区图像视图上的 ImageAnalysisOverlayView，启用 textSelection，按官方 delegate 文档提供正确图像内容区域。检测 ImageAnalyzer 的硬件支持，验证窗口焦点、选字及复制的真实行为。该模块必须先做技术原型，不能将普通图片窗口的成功等同于全屏遮罩下成功。

OCR 按需触发，不在每次截图时自动识别。每次任务绑定 sessionID + selectionRevision；取消、修改选区或切换模式时取消相关任务并丢弃过期结果。全文和 Live Text 分析按需缓存，避免无条件执行两次 OCR。缓存仅属于当前会话。不要阻塞主线程；VisionKit UI 赋值在 MainActor，耗时处理遵循异步 API 与隔离规则。

## 9. 状态与事件

会话生命周期：idle → permissionCheck → capturing → selecting → selected → finishing → idle。selected 内部工具模式为 selection / rectangle / arrow / text / liveText；OCR 和导出分别有独立的任务状态，避免把所有组合塞进单一巨型枚举。

| 事件 | 处理 |
|---|---|
| 重复全局快捷键 | 当前会话存在则忽略，避免重入 |
| 捕获失败 / 拒绝权限 | 清理并返回 idle，显示原因 |
| OCR 开始 | 锁定当前输入图像，显示轻量进度，可取消 |
| OCR 完成 | 仅提交有效会话和版本的结果 |
| 进入标注 | 关闭 Live Text 交互层 |
| 进入 Live Text | 停止标注手势、锁定选区调整 |
| 保存取消 / 失败 | 返回原选区，不丢弃标注 |
| 完成或取消 | 取消任务、移除窗口、释放资源、恢复焦点 |

鼠标优先级：工具栏 > 文本编辑控件 > Live Text > 当前标注工具 > 控制点 > 移动/创建选区。保存对话框出现时暂停截图快捷键并避免遮罩盖住对话框。

## 10. 输出与配置

图片输出在内存合成实际像素尺寸 PNG，使用 NSPasteboard 写入 PNG，必要时同时提供 TIFF 表示以兼容常见应用。先完成编码，再更新剪贴板；检查写入结果，失败不关闭界面。文字输出为 .string，非空才写入。取消截图不产生新的剪贴板写入，但不撤销此前用户主动复制的内容。

NSSavePanel 仅在手动保存时打开；默认文件名 Screenshot_yyyy-MM-dd_HH-mm-ss.png，使用 UTType.png。保存成功结束会话；保存取消或失败保留界面。禁止自动保存、临时截图文件和历史记录。

UserDefaults 持久化快捷键键码及修饰键、遮罩、标注样式、OCR 偏好。设置无效时回退安全默认值。无数据库。

## 11. 权限、签名与部署

屏幕捕获需要 macOS 屏幕录制授权；首次使用明确解释用途，使用公开系统权限接口检查与申请，失败提示系统设置路径。全局快捷键优先使用不要求辅助功能或输入监控的注册方式；仅在确有必要且用户知情时申请额外权限。不请求完全磁盘访问、麦克风、摄像头等无关权限。

截图与 OCR 完全本地运行；截图应用无网络客户端、遥测、账号或内容日志；版本下载由用户主动打开 GitHub 或通过外部命令执行。操作结束释放图像、标注、分析结果；系统剪贴板内容由系统管理，不能承诺内存的取证级擦除。

本地 Xcode 工程：macOS App、SwiftUI、Bundle ID local.personal.simpleshot（暂定）、Team None、Sign to Run Locally（Ad Hoc）、个人版可关闭 App Sandbox。关闭沙盒不会绕过 TCC。无需付费开发者账号、公证或 App Store 发布；不关闭 SIP/Gatekeeper。保持安装路径与 Bundle ID 稳定，重新签名/构建仍可能导致权限重授。

```bash
# 核对实际环境
sw_vers
uname -m
xcodebuild -version
xcrun swift --version
# 以最终工程名为准
xcodebuild -project SimpleShot.xcodeproj -scheme SimpleShot \
  -configuration Release -derivedDataPath ./build build
# 退出旧版本后安装到个人 Applications 目录
mkdir -p "$HOME/Applications"
ditto ./build/Build/Products/Release/SimpleShot.app \
  "$HOME/Applications/SimpleShot.app"
codesign --verify --strict --verbose=2 "$HOME/Applications/SimpleShot.app"
open "$HOME/Applications/SimpleShot.app"
```

更新时应先退出旧版本并用完整新 bundle 替换旧 bundle，避免遗留文件。实际签名、安装及屏幕授权须在目标 Mac 验证。

## 12. 性能要求

以下是设计目标而非实测结果。先记录硬件、系统、显示器数量/分辨率、冷/热启动条件，Release 构建测量至少 30 次，报告中位数和 P95。

| 指标 | 建议目标 |
|---|---|
| 热启动快捷键至遮罩可交互 | 单屏中位数 ≤150 ms，P95 ≤300 ms |
| 选区拖动/标注 | 60 Hz 下尽量保持 16.7 ms 帧预算，120 Hz 下争取 8.3 ms |
| 工具栏 | 释放鼠标后 ≤100 ms |
| 常规 OCR | 热状态普通 1 MP 中英文选区中位数 ≤1 s |
| 待机 CPU | 接近空闲，无主动轮询或持续捕获 |
| 待机内存 | 争取 ≤60 MB；记录 OCR 前后及多屏峰值，不作为未验证承诺 |
| 截图应用主动网络请求/自动图片文件 | 0 |

采用 Instruments Time Profiler、Core Animation、Allocations、Leaks 和 signpost 记录 capture、overlayReady、OCR、export 时延。多屏或首次 OCR 单独报告。截图期间避免全屏图像复制，及时释放未使用显示器快照；不为降低指标牺牲高清输出。性能优化以测量为依据，不引入无意义后台预热或常驻录屏。

## 13. 开发顺序及验收

| 阶段 | 交付 / 退出条件 |
|---|---|
| M0 技术验证 | 在真实 Mac 验证最新 SDK、本地签名、全局热键、ScreenCaptureKit、Live Text 全屏原位中文选字；未通过先解决，不扩大开发 |
| M1 截图核心 | F1 → 框选 → Enter 粘贴高清图，无文件；支持权限异常和取消 |
| M2 原位编辑 | 工具栏、选区调整、矩形箭头文字、撤销重做、PNG 导出 |
| M3 OCR | 中文/英文/混排、全文复制、原位拖选、重复复制、异步取消 |
| M4 设置与适配 | 原生设置、快捷键冲突、Retina/多屏、深色、全屏 Space、本地 Release 部署 |
| M5 稳定性 | 完成测试矩阵及性能测量，修复问题；不自动添加新功能 |
| M6 图标与发布 | 集成图标；GitHub Actions 构建测试、生成 ZIP 和校验值、发布 Release；目标 Mac 下载安装及升级、回滚实测 |

### 验收矩阵

| ID | 用例 | 通过条件 |
|---|---|---|
| T01 | 快捷键及冲突 | 正常启动；占用时提示，保留旧绑定 |
| T02 | 框选/遮罩/工具栏 | 高亮、外围变暗、工具栏紧邻选区且不出屏 |
| T03 | 反向拖选、移动、8 方向缩放 | 边界正确，无负尺寸 |
| T04 | Retina 及非 Retina | 输出像素尺寸与选区一致，无错位 |
| T05 | 多屏及负坐标 | 各屏独立截图正确，断开屏幕安全退出 |
| T06 | 矩形、箭头、文字 | 预览与导出一致，中文输入正常 |
| T07 | 撤销重做 | 历史一致，新操作清除重做栈 |
| T08 | 中文/繁体/英文/混排 OCR | 常规清晰样本可读，人工核对错误 |
| T09 | 原位拖选文字 | 无保存、无贴图，直接复制部分文字并重复选择 |
| T10 | OCR 无结果/取消/过期 | 不污染剪贴板，不出现陈旧结果 |
| T11 | 模式及焦点 | OCR、标注、选区、输入法无事件冲突 |
| T12 | 图片复制与保存 | 预览、微信、浏览器等可粘贴；仅主动保存生成文件 |
| T13 | Esc 取消 | 不额外写剪贴板、不生成文件、释放窗口 |
| T14 | 权限拒绝与撤销 | 明确提示，恢复后正常使用 |
| T15 | 设置 | 原生风格，浅深色、键盘操作，设置即时持久化 |
| T16 | 全屏 Space / 焦点 | 能在支持环境截图，退出后恢复焦点 |
| T17 | 连续截图 100 次 | 无崩溃、无持续增长的资源泄漏 |
| T18 | 断网、本地签名 | OCR 正常，无主动网络；脱离 Xcode 独立运行 |
| T19 | 性能 | 按第 12 节记录实际指标与偏差 |
| T20 | App 与菜单栏图标 | Finder、关于页、菜单栏、深浅色及小尺寸正常 |
| T21 | CI | 推送或 PR 自动构建并执行单元测试；失败阻止发布 |
| T22 | Release | 正式 tag 生成匹配版本的 ZIP、SHA-256；签名和架构核验通过 |
| T23 | 下载安装 | 目标 Mac 校验、解包、安装、首次启动与截图授权成功 |
| T24 | 更新与回滚 | 保留设置，完整替换 bundle；失败可恢复上一版 |
| T25 | 更新安全 | 不接受错误校验值、架构、Bundle ID 或预发布版本；不自动绕过 Gatekeeper |

OCR 样本含网页、PDF、代码、终端、深浅背景、小字号和中英混排；复杂表格仅尽力识别。单元测试覆盖坐标舍入、裁剪、箭头几何、撤销栈、会话失效、设置回退；系统授权与真实 Live Text 交互需人工或 UI 测试。

## 14. 风险与待确认项

| 风险 | 应对 |
|---|---|
| Live Text 在截图遮罩窗口内焦点或事件异常 | M0 优先验证；正确配置内容区域及 key window；必要时自定义 Vision 选字层作为独立备选，全文降级不等于完整验收 |
| 全局快捷键缺少现代替代 | 受支持公开接口优先；单适配模块保留旧注册 API 例外 |
| 多屏捕获延迟、Retina 裁剪误差 | 独立显示器快照、实际比例、测试矩阵、性能测量 |
| 本地重签名导致 TCC 授权变化 | 稳定安装路径及 Bundle ID，必要时重新授权 |
| OCR 代码符号识别不准确 | 可关闭语言纠正，不承诺逐字符准确 |
| 旧系统与新 SDK 不兼容 | 首次开发核对本机版本，不增加历史兼容层 |

待确认：真实 macOS 版本、CPU 架构、显示器配置、GitHub OWNER/REPO 与仓库可见性；图标分层源文件尚未制作。项目名称、默认快捷键、尺寸、最低系统版本、性能指标为设计决策，可按实际硬件调整。文档不是已完成工程，未编译、未真机测试；API 具体签名以安装 SDK 和官方文档为准。

## 15. 图标与视觉资源规范

### 15.1 App 图标

沿用已生成的蓝色截图/OCR 图标作为视觉方向：蓝青色层次、白色选区四角、文字识别符号与鼠标指针。现有 PNG 是带白色背景与阴影的概念效果图，并非可直接导入 Icon Composer 的分层生产资源。保留原始图作为设计参考；正式资源需要重新分层或制作透明边缘的干净图稿，不直接将白底预览缩放后作为 AppIcon。

- 优先使用最新稳定 Xcode 配套的 Icon Composer，采用背景层、选区符号层、OCR 符号层；指针为可选层，小尺寸辨识度不足时去掉。避免将已有高光、外阴影和圆角重复烘焙到系统处理后的图标。
- 以 1024×1024 设计画布建立源资源；背景覆盖画布，前景独立透明，按 Icon Composer 的 macOS 预览校正安全区域、圆角及系统材质。
- 检查默认、深色、透明/着色等当前系统支持的外观；不要求用户可切换多套图标。
- 采用 AppIcon.icon 作为工程中的唯一主图标来源；若分层资源尚未制作完成，可使用 Xcode 支持的 AppIcon.appiconset 作为临时方案，按 SDK 要求提供各尺寸（16、32、128、256、512 pt 及对应 1x/2x），不要同时维护两套生效图标。
- 在 Finder、应用切换器（如适用）、系统设置、关于页、安装包预览和 16/32 px 小尺寸中验收。App 图标不可替代菜单栏模板图标。

### 15.2 菜单栏与工具栏

菜单栏独立使用单色模板图标（优先 SF Symbols 中适合的截图符号，例如 viewfinder；实际 SDK 验证），或自制单色矢量 PDF，标记为 template，自动适配深浅色、菜单栏背景和系统高亮；不使用彩色 App 图标缩略图。工具栏统一 SF Symbols、原生按钮样式、可访问名称与提示。关于页使用最终 App 图标，不另设计品牌插画。

### 15.3 资源管理与验收

将设计源图、分层文件及预览纳入 Git；不提交重复生成的大量位图或构建缓存。CI 检查资源路径、AppIcon 配置、构建日志及产物图标是否被编译；视觉验收在真实 Mac 进行。图标变化作为正常版本发布，不需要独立更新机制。

## 16. GitHub Actions、发布与更新

### 16.1 方案决策

个人使用，建议 GitHub 私有仓库；不默认开放源码。GitHub Actions 在云端编译，GitHub Releases 持久保存安装包，用户在 Mac 上主动下载和更新。Actions artifact 只用于临时诊断或测试，不充当正式下载地址。首版不集成 Sparkle、不运行后台检查、不做静默安装或自动重启。关于页提供「检查更新…」按钮，调用 NSWorkspace 打开仓库 Releases 页面，应用自身不访问网络。CLI 更新作为可选辅助脚本，不要求安装 Homebrew 或 gh 才能运行 App。

不需要 Apple Developer Program 会员、Apple ID 密钥、Developer ID 证书或公证凭据才能在 Actions 上编译并进行 Ad Hoc 签名。但云端下载的 Ad Hoc 应用并不等同于本机 Xcode 运行：Gatekeeper 可能拦截，必须在目标 Mac 验证安装。不能承诺无提示安装、跨版本 TCC 授权连续性或面向公众的可信分发。若系统允许，在核验来源后使用系统设置「隐私与安全性」中的单应用打开许可；若仍无法启动，回退至本机源码构建。禁止关闭 Gatekeeper/SIP，禁止将移除隔离属性作为默认安装步骤。

### 16.2 工作流及版本控制

- ci.yml：push、pull_request、workflow_dispatch；contents: read；构建 Debug/Release、执行无需屏幕权限的 Swift Testing 单元测试；取消同分支过时运行。UI、TCC、真实 OCR 选字及流畅度测试在本机进行。
- release.yml：正式版本 tag（vMAJOR.MINOR.PATCH）触发，或手动分发已存在 tag；只构建指定 tag 的 commit。发布前必须重新运行同等测试并验证版本、架构、签名、资源和归档；失败不创建正式 Release。
- 使用官方稳定 macOS ARM64 runner。GitHub 已公布 xcode-27 runner 正式可用，runner 清单中包含 Xcode 27.2；初始 CI 基线选 xcode-27，明确 DEVELOPER_DIR，不用 macos-latest 隐式漂移。工具链升级单独 PR 验证，记录 xcodebuild -version、swift --version、sw_vers 与 git SHA。runner 镜像会变化，不保证永久保留特定补丁版本；缺少指定 Xcode 时明确失败，不回退 Beta。ARM64 是暂定目标，Intel 不自动兼容。
- MARKETING_VERSION 与 tag 去掉 v 后一致；CURRENT_PROJECT_VERSION 使用唯一递增构建号（如专用发布 workflow 的 github.run_number，迁移工作流时保持递增）。保持 Bundle ID 与安装路径不变。Release 采用 SemVer，预发布不标为 latest。
- GitHub Actions 仅 release job 按需使用 contents: write，其他 job 默认 read；使用内置 GITHUB_TOKEN，不存放个人 PAT、Apple 密钥。固定第三方 Actions 到审查过的完整 commit SHA，并通过 Dependabot 或人工审查升级。禁止 pull_request_target 执行不可信 PR 代码；保护 main 和发布 tag，限制可触发发布的维护者。私有仓库 macOS runner 计费及额度按账户计划核查，避免每个小提交都执行昂贵的完整 Release。

### 16.3 构建和发布参考实现

下例为待落地的 workflow 模板，不是已运行的工程。checkout 的占位 SHA 必须替换为当前稳定版经过审查的真实完整 SHA；共享 scheme、测试 target 和项目路径须先提交。CI 可重用相同的 build/test 步骤。不要把占位符提交为可运行配置。

```yaml
name: Release
on:
  push:
    tags: ['v*']
permissions:
  contents: read
concurrency:
  group: release-${{ github.ref }}
  cancel-in-progress: false
jobs:
  build-release:
    runs-on: xcode-27
    permissions:
      contents: write
    env:
      DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer
    steps:
      - uses: actions/checkout@REPLACE_WITH_REVIEWED_FULL_COMMIT_SHA
      - name: Validate toolchain and tag
        shell: bash
        run: |
          set -euo pipefail
          xcodebuild -version
          xcrun swift --version
          sw_vers
          [[ "$GITHUB_REF_NAME" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
      - name: Test
        run: |
          xcodebuild -project SimpleShot.xcodeproj -scheme SimpleShot \
            -destination 'platform=macOS,arch=arm64' \
            -configuration Debug -derivedDataPath build/test \
            CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= test
      - name: Build and package
        run: bash scripts/package.sh
      - name: Publish release
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          gh release create "$GITHUB_REF_NAME" \
            dist/SimpleShot-macos-arm64.zip dist/SHA256SUMS \
            --verify-tag --generate-notes --title "SimpleShot $GITHUB_REF_NAME"
```

建议后续将 build job 与 publish job 分开，以进一步限制写权限；个人项目可先用上面的单 job 最小实现。重复 tag 发布失败应显式处理，不自动覆盖既有产物。手动触发的实现如增加 workflow_dispatch，应校验所选 tag 已存在且 checkout 该 tag，而不是随意发布 main。

`scripts/package.sh` 参考：

```bash
#!/bin/bash
set -euo pipefail
version="${GITHUB_REF_NAME#v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
xcodebuild -project SimpleShot.xcodeproj -scheme SimpleShot \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/release \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER" build
app=build/release/Build/Products/Release/SimpleShot.app
codesign --verify --strict --verbose=2 "$app"
[[ "$(lipo -archs "$app/Contents/MacOS/SimpleShot")" == arm64 ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == local.personal.simpleshot ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]]
mkdir -p dist
# ditto 保留 bundle 结构和资源，不使用普通文件拼接
ditto -c -k --sequesterRsrc --keepParent "$app" dist/SimpleShot-macos-arm64.zip
(cd dist && shasum -a 256 SimpleShot-macos-arm64.zip > SHA256SUMS)
```

以 Xcode 自身构建签名为首选，若工程加入嵌套 helper 或 framework，则按由内到外的正确签名顺序处理，不用 `codesign --deep` 粗暴重签。发布前可在临时目录解压验证签名及资源。ZIP 是首选格式；DMG 仅在确有拖拽安装需求时作为 P1，使用 hdiutil 生成，不引入额外打包依赖。版本号与 commit SHA 写入发布说明或构建元数据，README 说明未公证和安装要求。

### 16.4 下载、安装与版本更新

正式下载入口：`https://github.com/OWNER/REPO/releases/latest`，OWNER/REPO 待创建仓库后填写。公开仓库可使用 `/releases/latest/download/SimpleShot-macos-arm64.zip`；私有仓库须登录网页或使用已认证的 GitHub CLI。不要将 token 嵌入 App、脚本、URL 或日志。

可选命令行下载（先 `gh auth login`，用具备仓库读取权限的账户）：

```bash
gh release download --repo OWNER/REPO \
  --pattern SimpleShot-macos-arm64.zip --pattern SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

SHA-256 检查损坏和不一致，不是独立的发布者身份证明；同一仓库若被攻陷，校验文件也可能被篡改。只信任自己的仓库与已审核提交，保护账户和发布权限。

安装/更新流程：

1. 检查最新正式 Release 版本是否高于当前版本；不默认安装预发布或降级。
2. 下载 ZIP 和 SHA256SUMS 到独立临时目录，校验 SHA-256；失败立即停止。
3. 使用 ditto 解包到暂存目录，校验 App Bundle ID、版本、CPU 架构、最低系统要求和 `codesign --verify --strict`。Ad Hoc 校验只说明代码完整性，不代表 Apple 公证。
4. 若首次安装，将应用移动至固定的 `~/Applications/SimpleShot.app`；更新时先退出旧应用并确认进程结束，将旧 bundle 移到同一文件系统的备份路径，再移动新 bundle 到固定位置，避免覆盖式复制残留旧文件。
5. 启动新版本，在目标 Mac 验证截图、OCR、菜单栏和原有设置；如 Gatekeeper 或 TCC 阻止运行，遵循系统授权流程。不能保证重签后保留屏幕录制权限。
6. 新版验证通过后删除旧 bundle 备份；失败则退出新版、恢复旧 bundle，并保留日志及诊断信息。保留最近至少一个可用 Release，支持显式回滚。不要删除 UserDefaults；若今后需要设置迁移，必须可兼容上一版或单独备份。

`update.sh` 若实现，应作为独立用户主动执行脚本，使用固定仓库和固定安装路径、严格错误处理、临时目录清理及更新锁；校验失败不动旧版，不使用 sudo，不自动移除 quarantine，不从网络下载脚本后直接执行。首版允许手动下载和替换即可，自动化 CLI 更新属于 P1。App 内只展示当前版本和打开 Releases 的入口，保持截图工具纯本地、无后台网络。

### 16.5 发布验收与运维

首个 Release 使用真实目标 Mac 完成从 GitHub 下载到安装、系统安全提示、授权、截图 OCR 的完整测试；再发布第二个版本验证设置保留、重新授权、失败回滚。GitHub runner 不能替代本机 GUI/权限验收。GitHub Actions 构建通过不意味着应用已经满足全部产品验收。若目标 Mac 无法顺利运行下载的 Ad Hoc 包，可使用同一 tag 的源码在本机编译，必要时考虑个人 Mac 上的 self-hosted runner（仅可信私有仓库，注意本机安全及可用性）。若未来对外发布或要求无提示自动更新，再另行评估 Developer ID、公证及经过签名的更新框架，不纳入当前范围。

## 17. 官方参考

- [Xcode SDK 与系统要求](https://developer.apple.com/xcode/system-requirements)
- [Xcode 27 Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)
- [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- [SwiftUI](https://developer.apple.com/documentation/swiftui)
- [Observation](https://developer.apple.com/documentation/observation)
- [AppKit](https://developer.apple.com/documentation/appkit)
- [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit)
- [SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager)
- [现代 Vision OCR](https://developer.apple.com/documentation/vision/recognizetextrequest)
- [ImageAnalyzer](https://developer.apple.com/documentation/visionkit/imageanalyzer)
- [Live Text 交互](https://developer.apple.com/documentation/visionkit/enabling-live-text-interactions-with-images)
- [ImageAnalysisOverlayViewDelegate](https://developer.apple.com/documentation/visionkit/imageanalysisoverlayviewdelegate)
- [ServiceManagement](https://developer.apple.com/documentation/servicemanagement)

- [Apple Icon Composer](https://developer.apple.com/icon-composer/)
- [App 图标设计规范](https://developer.apple.com/design/human-interface-guidelines/app-icons/)
- [Apple macOS 分发](https://developer.apple.com/macos/distribution/)
- [GitHub runner 镜像](https://github.com/actions/runner-images)
- [Xcode 27 ARM64 runner 清单](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
- [GitHub Releases 下载链接](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases)
- [GitHub CLI release download](https://cli.github.com/manual/gh_release_download)

**最终交付标准：一键截图，原位标注，原位中文 OCR，直接复制，不自动保存，无需开发者账号，原生、流畅、简单。**
