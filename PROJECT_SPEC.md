# MDPreview 架构规范 (PROJECT_SPEC)

> **定位**：一款 100% 原生的 macOS Markdown 阅读 / 轻量编辑器。
> 不嵌 WebView、不跑 JS 引擎，`.md` 文本经 [`apple/swift-markdown`](https://github.com/apple/swift-markdown)
> 解析成 AST，再排成一个 `NSAttributedString` 放进只读 `NSTextView`（TextKit 1）；编辑器用 TextKit 2 (`NSTextView`)。
>
> 当前版本 **v1.5.0** · 运行需 **macOS 14+** · 构建需 **Xcode 16+** · MIT

本文件描述**当前实际实现**与**之后的候选计划**。已知未落地的能力集中在
[§8 已知限制](#8-已知限制known-gaps) 和 [§9 路线图](#9-路线图roadmap)，不要把路线图当成现状。

---

## 1. 设计原则

| 原则 | 含义 | 现状 |
| :-- | :-- | :-- |
| **零 WebKit** | 不加载 Web 渲染进程；冷启动快、内存低、滚动跟手 | ✅ 全链路原生 |
| **文档中心** | 依托 `DocumentGroup` + `FileDocument`，白拿多窗口 / 多标签 / 代理图标 / 版本快照 / 自动保存 | ✅ |
| **Finder 亲和** | `.md` 文件关联、拖入打开、空格键预览 | ✅ 关联 + 拖入 + Quick Look 预览 / 缩略图扩展 |
| **渐进材质** | macOS 26+ 用 Liquid Glass (`.glassEffect`)，14/15 回退 `.ultraThinMaterial` | ✅ 有统一抽象，覆盖面还小 |
| **解析与 UI 解耦** | 解析核心是独立 SPM 库，可单测、可给扩展复用 | ✅ `MDPreviewCore`，App 与两个 Quick Look 扩展共用 |

**非目标**（当前阶段明确不做）：所见即所得编辑、协同、插件系统、云同步、手动保存。iOS / iPadOS 版在 2.1 之后做，见 [§9](#9-路线图roadmap)。

---

## 2. 技术栈

| 层 | 选型 | 说明 |
| :-- | :-- | :-- |
| 语言 | **Swift 6**（`SWIFT_VERSION = 6.0`，严格并发） | 模型层普遍 `Sendable` |
| App / 窗口 | **SwiftUI `DocumentGroup` + `NavigationSplitView`** | 菜单命令经 `FocusedValue` 桥接到当前窗口 |
| 阅读态渲染 | **只读 `NSTextView`（TextKit 1）** + `ReaderRenderer` 排出的整篇 `NSAttributedString` | 代码块 / 引用 / 标题线用 `NSTextBlock`，表格用 `NSTextTable`（两者只有 TextKit 1 支持） |
| 编辑态 | **TextKit 2**：`NSTextView.scrollableTextView()`（`NSTextLayoutManager`） | 纯文本、等宽、关闭智能标点 / 拼写 |
| Markdown 解析 | **`apple/swift-markdown`**（cmark-gfm） | 用 `revision` 精确锁定 commit，不发 semver |
| 代码高亮 | 自研 `NativeSyntaxHighlighter`（逐行 + 正则分词） | 7 种语言 + 通用兜底 |
| 本地化 | **String Catalog**（`Localizable.xcstrings`，`en` + `zh-Hans`） | `L` 的键即属性名，英文在 `defaultValue` |
| 偏好设置 | `@AppStorage` + `Settings` 场景 | 键集中在 `PrefKey` |
| Finder 预览 | Quick Look 预览扩展（view-based）+ 缩略图扩展 | 沙盒，复用 `ReaderRenderer` |
| 材质 / 动效 | `glassEffect` (macOS 26) / `ultraThinMaterial` 回退 + SwiftUI 弹簧动画 | 封装成 `adaptiveGlass()` 修饰器 |
| 文件类型 | `net.daringfireball.markdown`（导入声明）+ `public.plain-text` | 见 `Sources/App/Info.plist` |

---

## 3. 工程结构

```
md-reader/
├── Package.swift              # SPM：MDPreviewCore 库（defaultLocalization en，含 xcstrings 资源）+ 测试
├── project.yml                # XcodeGen：App + 两个 Quick Look 扩展 → MDPreview.xcodeproj
├── package_app.sh             # Release 构建 → 扩展带 entitlements 签名 → 签 App → 打 DMG
├── .github/workflows/ci.yml   # macos-15：swift build/test + xcodegen + xcodebuild
│
├── Sources/
│   ├── App/                           # App 目标（薄壳）
│   │   ├── MDPreviewApp.swift         # @main：DocumentGroup + Settings + .commands（视图 / 缩放 / 打印）
│   │   ├── Info.plist                 # 文档类型 / UTI；CFBundleDevelopmentRegion = en，CFBundleLocalizations
│   │   ├── InfoPlist.xcstrings        # 文档类型名的中文
│   │   └── Assets.xcassets
│   ├── QuickLookPreview/              # 空格预览扩展：PreviewViewController（QLPreviewingController）
│   ├── QuickLookThumbnail/            # 缩略图扩展：ThumbnailProvider（QLThumbnailProvider）
│   │
│   └── MDPreviewCore/
│       ├── Models/                    # MarkdownDocument / MarkdownBlock / TOCItem / EditorState(+DocumentStats)
│       ├── Preferences/
│       │   ├── AppPreferences.swift   # PrefKey、ReaderStyle（排版参数）、FontZoom、ThemeController
│       │   └── PreferencesView.swift  # Settings 窗口
│       ├── Resources/
│       │   ├── Strings.swift          # enum L：全部界面文字
│       │   └── Localizable.xcstrings  # en + zh-Hans
│       ├── Engine/
│       │   ├── MarkdownASTParser.swift        # AST → [MarkdownBlock] + TOC + stats；NSCache(32) + prewarm
│       │   ├── AttributedStringBuilder.swift  # 行内 AST → 语义 AttributedString（intent + AppKit 动态色，不定字体）
│       │   ├── NativeSyntaxHighlighter.swift  # 代码块着色（只上色）
│       │   ├── ReaderRenderer.swift           # [MarkdownBlock] + ReaderStyle → NSAttributedString + 标题位置表
│       │   ├── MarkdownSourceHighlighter.swift# 编辑器源码着色扫描器
│       │   └── FileMonitor.swift              # 单文件监听（热重载）
│       ├── System/
│       │   ├── DocumentPrinter.swift  # 打印 / 导出 PDF：同一渲染器 → 离屏 ReaderTextView → NSPrintOperation
│       │   └── QuickLookSupport.swift # 给扩展用的预览视图 / 缩略图绘制入口
│       └── UI/
│           ├── MainDocumentView.swift       # 视图路由 + 防抖解析 + 任务回写 + 热重载 + 打印桥
│           ├── Glass/                       # adaptiveGlass()、工具栏分段控件
│           ├── Reading/
│           │   ├── NativeReaderView.swift   # SwiftUI 外壳 + ReaderTextRepresentable + ReaderTextView
│           │   ├── RemoteImageCache.swift   # 远程图片缓存，加载完通知重排
│           │   └── TOCSidebarView.swift
│           ├── Editor/
│           │   ├── NativeEditorView.swift   # scrollableTextView()；字号 / 源码着色 / 行号由偏好控制
│           │   └── LineNumberRulerView.swift# TextKit 2 行号栏
│           └── Components/FloatingStatusCapsule.swift
│
└── Tests/MDPreviewCoreTests/       # swift-testing：解析 / 渲染 / 阅读视图交互 / 本地化 / 源码着色 / FileMonitor / 打印
                                    # + 手动快照（MDP_SNAPSHOT_DIR）与性能探针（MDP_PERF）
```

---

## 4. 渲染管线

```
 .md 文本
   │  MarkdownASTParser.parse(markdown:)          [NSCache 命中直接返回]
   ▼
 ParsedDocument { blocks: [MarkdownBlock], tocItems, stats }
   │  块里的行内内容是「语义」AttributedString：
   │  inlinePresentationIntent（强调 / 加粗 / 代码 / 删除线）+ link + AppKit 动态色（高亮底色、代码着色）
   │
   │  ReaderRenderer(style: ReaderStyle, baseURL:, imageProvider:).render(blocks)
   ▼
 RenderedDocument { text: NSAttributedString, headings: [(id, 字符位置)] }
   │
   ├─▶ ReaderTextView（只读 NSTextView，TextKit 1）   阅读区 / Quick Look 预览
   ├─▶ 离屏 ReaderTextView（浅色、贴满纸宽）         打印 / 导出 PDF
   └─▶ NSLayoutManager 直接绘制                       Quick Look 缩略图
```

**排版规则**（`ReaderRenderer`）：

- 字体、字号、行距全部在这里按 `ReaderStyle` 定，解析结果里不带字体，所以改偏好不需要重新解析。
- 每个段落一个段落样式。块间距用 `paragraphSpacing`；带 `NSTextBlock` 的块用 block 的 margin。
- 代码块：满宽 `NSTextBlock`，底色 + 细边框 + 12pt 内边距，等宽字体。
- 引用：满宽 `NSTextBlock`，左边框 3pt 强调色，文字次要色；内部块递归渲染，`textBlocks` 由外到内叠加。
- H1 / H2：带下边框的 `NSTextBlock`。分割线：只有下边框的空 block。
- 表格：`NSTextTable`，每个单元格一个 `NSTextTableBlock` 段落；表头底色 + 隔行底色，列对齐来自 Markdown。
- 列表：标记（`•` / 序号 / 复选框）+ 制表符，`headIndent` 让折行对齐正文；嵌套时缩进累加。
- 任务复选框：SF Symbol 附件，带 `.mdTaskOrdinal`（块内第几个复选框）/ `.mdTaskChecked` 自定义属性；点击时由 `ReaderPieces` 按当前块查出源行号。
- 图片：`FittingImageAttachment`，超过行宽时等比缩小；本地图片同步读，远程图片走 `RemoteImageCache`，
  加载完发通知让阅读区重排；失败显示占位文字。
- 颜色都是动态色；带透明度的颜色包一层 provider（直接 `withAlphaComponent` 会按当时外观定死）。
  `NSTextBlock` 画边框时忽略透明度，所以边框用不透明灰。

**解析触发**（`MainDocumentView.scheduleParse`）：小文档同步解析；大文档 250ms 防抖后后台解析。
阅读区在 `blocks` / 样式 / baseURL 任一变化时重排整篇，保持滚动位置和选区；只强制排到原视口底部。
（160KB 文档：解析约 0.11s，生成属性串约 0.09s。）

**任务回写**（`MainDocumentView.toggleTask`）：阅读区 `mouseDown` 命中复选框附件 → 按源行号用正则
`\[[ xX]\]` 就地替换 → 写回 `document.text` → 重新解析。

---

## 5. 状态与交互

| 关注点 | 实现 |
| :-- | :-- |
| 视图模式 | `EditorState.viewMode`；工具栏分段控件直接绑定；菜单命令经 `FocusedValue(\.editorState)`，放在系统「显示 / View」菜单里 |
| 大纲开合 | `EditorState.showTOC` ↔ `NavigationSplitViewVisibility` 在 `onChange` 里双向同步 |
| 大纲跳转 | 点击写 `targetScrollId` → 阅读区按标题字符位置算出行矩形 → 滚动剪辑视图（减少动态效果时不做动画）→ 把 `targetScrollId` 复位，同一项可再点 |
| 大纲联动 | 监听剪辑视图 `boundsDidChange`：视口顶部往下 80pt 处的字符之前最后一个标题即当前章节，下一轮 runloop 写 `activeHeadingId` |
| 链接 | `NSTextViewDelegate.clickedOnLink`：`#锚点` 按 GitHub 规则生成的 slug 找标题；相对路径基于文档目录解析，`.md` 用本 App 打开，其他交给系统 |
| 查找 | 阅读区与编辑器都是 `NSTextView`，`usesFindBar`；`⌘F` 走系统菜单 |
| 偏好设置 | `@AppStorage`；阅读区读 `ReaderStyle`，编辑器读字号 / 着色 / 行号；主题由 `ThemeController` 设 `NSApp.appearance` |
| 编辑器安全 | `updateNSView` 仅在外部变更且不在编辑、不在组字时回灌；回灌后钳制并恢复选区 |
| 编辑器着色 | `renderingAttributesValidator`（显示层，不进 undo）；偏好开关装上 / 卸下 |
| 编辑器行号 | `LineNumberRulerView`：只读 `textLayoutManager`（碰 `layoutManager` 会退回 TextKit 1）；按源码行编号，光标行加深 |
| 热重载 | 每个 `fileURL` 一个 `FileMonitor`；无本地改动静默重载，冲突时询问，文件被删显示横幅 |
| 字数统计 | CJK 逐字计，拉丁按词计 |

---

## 6. 材质、排印与无障碍

- `adaptiveGlass()`：macOS 26 用 `.glassEffect`，否则 `ultraThinMaterial`。用在状态胶囊、大纲侧边栏。
- 排印默认值（`ReaderStyle.default`）：正文 15pt、行高倍数 1.45、版心 820pt、系统字体。
  标题按正文的 1.8 / 1.45 / 1.2 / 1.05 / 1.0 / 0.93 倍；代码约 0.88 倍等宽体。
- 字体可选系统 / 衬线 / 等宽。衬线体用 New York，中文回退到宋体（显式 cascade list）。
- 版心：`ReaderTextView` 按视图宽度算左右边距，窗口比版心宽时居中，最窄 32pt。
- 主题：跟随系统 / 浅色 / 深色，改 `NSApp.appearance`。
- 无障碍：阅读区与编辑器本身是 `NSTextView`，VoiceOver 可逐行读；大纲项读作「N 级标题，标题」，
  折叠按钮、视图模式切换、字数胶囊都有标签；复选框图片带描述。
  「增强对比度」下边框与代码底色加深；「减少动态效果」下视图切换、大纲、滚动都不做动画。
  macOS 没有 Dynamic Type，字号由偏好和 `⌘=` / `⌘-` 控制。

---

## 7. 构建与发布

| 环节 | 命令 / 文件 |
| :-- | :-- |
| 核心单测 | `swift test`（swift-testing；解析 / 渲染 / 阅读视图交互 / 本地化 / 源码着色 / `FileMonitor` / 打印）。仓库在 iCloud 目录时加 `--scratch-path` 指到别处 |
| 生成工程 | `brew install xcodegen && xcodegen generate` → `MDPreview.xcodeproj` |
| 运行 / 预览 / 归档 | `open MDPreview.xcodeproj`（需完整版 Xcode，非 CLT） |
| 打包 DMG | `./package_app.sh`：Release 免签构建 → `ditto` 到 `/tmp` 清扩展属性 → 两个扩展带 entitlements ad-hoc 签名 → 带沙盒 entitlements 签 App → `hdiutil` 组 DMG |
| CI | `.github/workflows/ci.yml`：`macos-15` 跑 `swift build` / `swift test` / `xcodebuild`（`CODE_SIGNING_ALLOWED=NO`） |
| 分发 | 从 2.0 起只发 Mac App Store（`archive_app_store.sh`）；GitHub Release 不附 DMG（2026-10-16 定） |

依赖策略：`swift-markdown` 上游无 semver tag，`Package.swift` 用 `revision` 锁 commit；`Package.resolved` 不入库
（在 Xcode 与命令行 SPM 之间 `originHash` 抖动无意义）。升级 = 改 revision → `swift package update` → 验回归。

---

## 8. 已知限制（Known Gaps）

| # | 限制 | 影响 | 计划 |
| :-- | :-- | :-- | :-- |
| G8 | 行内图片仅占位符；单段落多图按普通段落处理；无数学公式；HTML 块按等宽灰字原样显示 | 富文档还原度不足 | v2.1（图片点击查看除外） |
| G10 | 代码着色为启发式逐行正则，跨行字符串 / 复杂语法会错色；语言有限 | 观感瑕疵 | 暂不排期 |
| G14 | 代码块不横向滚动，长行折行显示；`NSTextBlock` 没有圆角 | 与 v1.2 的 SwiftUI 版观感不同 | 接受 |
| G16 | Quick Look 扩展在沙盒里没有网络权限，远程图片显示占位；相对路径图片能否读到取决于系统授予的访问范围 | 预览图片不全 | 接受 |
| G17 | 核心库静态链接进 App 和两个扩展，DMG 从约 3.6MB 变成约 7.5MB | 体积 | 暂不排期（可改成动态框架） |
| G18 | 1.x 的 DMG 没有公证 | 首次打开要到「隐私与安全性」点「仍要打开」 | 不再处理：2.0 起只发 App Store |

**v1.5 已解决**：~~G12 静默刷新标成「已编辑」、文件删后停止监听~~、~~G15 每次改动整篇重排~~。
**v1.3 已解决**：~~G1 阅读区不能跨块选择 / 无 ⌘F~~、~~G2 无偏好设置~~、~~G3 编辑器无行号~~、
~~G6 只有中文~~、~~G7 无 Quick Look~~、~~G9 无障碍~~、~~G13 超长块打印溢出~~（打印改由 `NSTextView` 按行分页）。
**v1.2 已解决**：~~G4 无 PDF / 打印~~、~~G5 无外部修改监听~~。

---

## 9. 路线图（Roadmap）

### v1.2 — ✅ 导出 PDF / 打印、外部修改热重载、字符串收敛（见 [Release v1.2.0](https://github.com/usernameistony/MDPreview/releases/tag/v1.2.0)）

### v1.3 — ✅ 阅读区重写 + 国际化 + 偏好设置

| 项 | 落地内容 |
| :-- | :-- |
| **1.3.1 阅读区** (G1) | `ReaderRenderer` 把整篇文档排成一个 `NSAttributedString`，放进只读 `ReaderTextView`。跨块选择、`⌘F`、查词、链接点击都由 `NSTextView` 提供。计划里的「岛屿块」混排没有做：代码块 / 表格 / 图片 / 复选框全部进同一段文本（`NSTextBlock` / `NSTextTable` / 附件），因此用 TextKit 1 而不是 TextKit 2。代码块的「复制」按钮去掉，改用选中 + `⌘C`。 |
| **1.3.2 偏好设置** (G2、G3) | `Settings` 窗口：字体、字号、行距、版心宽度、主题、编辑器行号、源码着色；`⌘=` / `⌘-` / `⌘0`；「恢复默认设置」。编辑器行号用 TextKit 2 的 `NSRulerView`，当前行只在行号上加深，没有整行底色（那需要换掉 `scrollableTextView()`，v1.2 试过，会冲突）。 |
| **1.3.3 本地化** (G6) | `Localizable.xcstrings`（61 条，英文计数带复数规则）；`Info.plist` 开发区域改 `en` 并声明 `en` / `zh-Hans`，系统菜单随之切换；文档类型名走 `InfoPlist.xcstrings`。自有的「视图」菜单并进系统「显示 / View」菜单（英文下原来会出现两个 View）。测试检查 catalog 完整、`Sources/` 无硬编码中日韩字符串。 |
| **1.3.4 Locale 行为** | 数字格式沿用 `%lld`；没有做 RTL 审查。 |
| **1.3.5 文档类型 / 菜单本地化** | 已做。样例文档按语言区分没有做（`SampleDocument.md` 只是仓库里的测试文档，App 首启不打开它）。 |
| **1.3.6 Quick Look** (G7) | 两个沙盒扩展：空格预览（`QLPreviewingController`，可滚动、可选择）和缩略图（文档开头画成一页纸）。都复用 `ReaderRenderer`。 |
| **1.3.7 无障碍** (G9) | 见 §6。 |
| **1.3.8 发布物** | `README.md`（英文）+ `README.zh-Hans.md`。签名公证未做（没有 Developer ID）。 |

### v1.4 — ✅ 编辑体验（随 [Release v1.5.0](https://github.com/usernameistony/MDPreview/releases/tag/v1.5.0) 发布，没有单独的 1.4.0）

| 项 | 落地内容 |
| :-- | :-- |
| **1.4.1 快捷格式** ✅ | 「格式」菜单：`⌘B` 加粗、`⌘I` 斜体、`⇧⌘K` 行内代码、`⌘K` 链接。有选区时包裹、再按一次取消；无选区时插入一对标记。`***x***` 能正确区分加粗与斜体。命令经响应链发给当前编辑器，阅读区、查找栏不受影响。 |
| **1.4.2 列表续写** ✅ | 回车续 `-` `*` `+` / `1.` `1)`（序号 +1）/ 任务项（新项未勾选）；光标在正文中间时后半段带到新项；空项上回车清掉标记。分割线、围栏代码块里不介入。 |
| **1.4.3 Tab 缩进** ✅ | 光标在列表项上或选区跨多行时，`Tab` / `⇧Tab` 整行加减 4 个空格（对 `- ` 与 `1. ` 都是合法嵌套）；其他情况仍插入制表符。 |
| **1.4.4 源码着色修正** ✅ (原 G11) | 原 G11 的「围栏只染 ``` 行」描述有误：实测围栏整块本来就会着色。真正的问题是 `**粗**` 被斜体规则匹配成斜体色，已修；行内代码里的标记不再着色；token 按位置排序，排版时只取落在该段的 token。160KB 文档整篇重扫约 19ms，所以没有做增量重扫，只把重扫延迟从 120ms 降到 60ms。 |
| **1.4.5 粘贴 / 拖入图片** ✅ | 编辑器改用 `MarkdownTextView`（`NSTextView` 子类，仍由 `scrollableTextView()` 创建，保持 TextKit 2）接管粘贴与拖放。图片存到 `<文档目录>/assets/`，文件名「文档名-时间」，同名顺延不覆盖，插入 `![](assets/…)`。插入前弹说明窗，带「不再显示」（只在选「插入」时记住；偏好设置里可重新打开）。未保存的文档提示先保存。粘贴板同时有文字时（Excel、网页）仍按文字粘贴。 |

实现上，快捷格式 / 续写 / 缩进的规则都在 `MarkdownEditing`（文本 + 选区 → 一次替换），编辑器用 `shouldChangeText` 应用，保证一次撤销；输入法组字时一律不介入。

### v1.5 — ✅ 性能与热重载（见 [Release v1.5.0](https://github.com/usernameistony/MDPreview/releases/tag/v1.5.0)）

| 项 | 落地内容 |
| :-- | :-- |
| **1.5.1 阅读区增量更新** ✅ (G15) | `ReaderRenderer.renderPiece` 按顶层块渲染；`ReaderPieces` 记住每块的片段，新块列表到来时从两端比对（`rendersSame`：不比 id 和列表项行号），只重渲染中间改动的块，只替换 text storage 里对应的一段。复选框改记「块内第几个」（`.mdTaskOrdinal`），点击时按当前块查行号，所以上方插一行不会让下面的块作废。远程图片加载完只重渲染含图片的块。行内代码、`==高亮==` 的底色改成共用对象（动态颜色按对象比较，每次新建会让所有块都被当成改过）。 |
| **1.5.2 热重载** ✅ (G12) | 静默刷新和冲突框里的「使用磁盘版本」走 `NSDocument.revert`（与「复原到上次存储的版本」同一条路），不再标成「已编辑」；找不到 NSDocument 或 revert 失败时退回直接改文本。`FileMonitor` 在文件被删后监听所在目录，同名文件再出现时重新挂载并报 `.modified`。 |

性能（`MDP_PERF=1 swift test --filter PerfProbe`，Debug 构建，160KB 文档，视口在文档中部，改一个字）：
整篇重排约 0.8 秒，增量更新约 30 毫秒。解析仍是整篇（约 180 毫秒），在后台线程，不占主线程。

### v2.0 — 改名 Markit，上架 Mac App Store（2026-10-16 上架，已合并进 main）

2.0.0 是第一个 App Store 版本（原计划叫 1.6.0；改名后定为 2.0.0：比所有旧版本号高，标签也不和已有的 `v1.0.0` 冲突）。原计划同时在 GitHub 发布公证 DMG，2026-10-16 改为只发 App Store。

改名：从 2.0 起 App 叫 **Markit**（「MDPreview」在 App Store 已被占用，而且 App 不只是预览）。商店名称 `Markit: Simple Markdown Editor`。
改的是用户看得到的名字：`PRODUCT_NAME`（`Markit.app`）、显示名、两个扩展的显示名、界面文字、README、隐私政策、DMG / pkg 文件名。
没改的：Bundle ID（`com.mdpreview.app`）、工程 / target / scheme 名、`MDPreviewCore` 模块名、本文档其余部分的叫法。GitHub 仓库名在发布当天改。

| 项 | 状态 |
| :-- | :-- |
| **2.0.1 沙盒** ✅ | 主 App 开 App Sandbox：用户选择的文件读写、app-scope bookmark、网络客户端、打印（`Sources/App/MDPreview.entitlements`，在 `project.yml` 里声明）。 |
| **2.0.2 文件夹授权** ✅ | 沙盒里只能访问打开的那个文件。`FolderAccess` 让用户在打开面板里选中文档所在文件夹（或其上级），存成 security-scoped bookmark，启动时恢复。用在三处：文档有本地图片时窗口顶部的提示条、点击指向本地文件的链接、粘贴图片写 `assets/`。设置里「文件夹访问」可查看、移除（只在沙盒版显示）。不在沙盒里时不做任何事。已在真实沙盒构建里验证：授权后图片显示、链接能打开、重启后授权仍在。 |
| **2.0.3 监听回退** ✅ | 沙盒里打不开文档所在目录，`FileMonitor` 在文件被删后改为每秒检查一次。 |
| **2.0.4 商店字段** ✅ | `Info.plist`：`LSApplicationCategoryType`（productivity）、`ITSAppUsesNonExemptEncryption = false`。 |
| **2.0.5 隐私清单** ✅ | `Sources/PrivacyInfo.xcprivacy` 打进 App 和两个扩展：不跟踪、不收集数据；required-reason API：`UserDefaults`（CA92.1）、`stat` / `fstat`（3B52.1）。依赖库没有用到这类 API。 |
| **2.0.6 隐私政策** ✅ | `docs/PRIVACY.md` / `docs/PRIVACY.zh-Hans.md`，README 链接。 |
| **2.0.7 开发者账号** | 账号已开通（2026-10-09），Team ID 写进 `project.yml`。Bundle ID 保持 `com.mdpreview.app`，App Store Connect 记录已建（Apple ID 6821136481）。Developer ID 证书已有；Apple Distribution / Mac Installer Distribution 证书还要确认。 |
| **2.0.8 归档上传** | 脚本已写，等证书到位后实跑。`archive_app_store.sh`：`xcodebuild archive` + `-exportArchive`（app-store-connect，自动签名），产物在 `/tmp`，导出 `.pkg`；`--upload` 直接上传。`package_app.sh`：有 Developer ID 证书时用它签名，存过 `notarytool` 凭据时自动公证并 staple；都没有时仍是 ad-hoc。版本号已改 2.0.0。 |
| **2.0.9 商店资料** | 未做。截图（1280×800 / 1440×900 / 2560×1600 / 2880×1800）、中英文描述和关键词、隐私问卷选「不收集数据」、年龄分级、价格、地区。 |
| **2.0.10 发布** | 未做。提交审核前，隐私政策的网址必须能打开，所以要先单独把隐私政策推到 main；审核通过后合并分支、推送、发 GitHub Release。 |

`package_app.sh` 打的本地 DMG 也开沙盒，和 App Store 版用同一份构建，签 App 时带上 `MDPreview.entitlements`。

还要确认：从 1.5（没开沙盒）升级到 2.0 后，偏好设置在 `~/Library/Preferences`，沙盒版读的是容器里的那份，字体、主题等设置可能回到默认值。要在真实升级场景里验证；如果确实丢失，用 `container-migration.plist` 迁移。

### v2.1 — 分屏同步、更完整的渲染（规划中，未开始）

2026-10-10 与用户讨论定下范围，2026-10-24 去掉保存一组。2.0.0 已上架，2.1 从 main 切新分支。
下面每一项都还没验证过，「做法」是思路，不是已经确认的实现。

2.1.1–2.1.4（手动保存、定时保存、崩溃恢复、「未保存」提示）2026-10-24 取消，编号空着不复用。
原因：iOS 上 `DocumentGroup` 没有关掉自动写盘的开关，手动保存要自己管草稿、后台被杀和离开文档的确认，代价大；
两个平台都保持系统默认的就地自动保存，行为一致。需要回退时用系统的「复原到 → 浏览所有版本」。

**分屏**

| 项 | 内容 |
| :-- | :-- |
| **2.1.5 同步滚动** | 编辑区和阅读区现在是两个独立的滚动视图，没有联动；`MarkdownBlock` 里只有任务列表项带源码行号。做法：解析时给每个顶层块记起止行号（swift-markdown 的节点有 `range`）；两边各做「行号 ↔ y 坐标」换算，块内按比例插值；用户正在滚的一边驱动另一边，程序触发的滚动忽略，避免来回抖。偏好设置里加「同步滚动」开关，默认开。不用整篇百分比：图片、表格、代码块多的文档会错位。行号映射做好之后，「点阅读区跳到编辑区对应行」「打字时阅读区跟到正在改的块」都很便宜，顺手做。 |

**阅读区渲染**（`ReaderRenderer` 同时给 Quick Look 预览和缩略图用，这三项都会影响到它们；Quick Look 扩展没有网络权限，G16）

| 项 | 内容 |
| :-- | :-- |
| **2.1.6 CJK 软换行** | 中文段落里的软换行现在渲染成空格（「行程。 数据」）。CJK 字符之间的软换行应该直接去掉。小改动，先做。 |
| **2.1.7 行内图片** (G8) | 现在只有独占一段的图片按块渲染；行内图片是占位符，一段里有多张图按普通段落处理。改成在段落文字里用 `NSTextAttachment` 放图，复用 `renderImage` 的加载、失败占位和 `RemoteImageCache`。要定的：宽度上限（版心宽度）、与文字基线的对齐、alt 文字。要保证 1.5.1 的增量更新仍然成立：远程图片加载完只重渲染含图片的块，行内图片所在的段落也要走这条路。 |
| **2.1.8 HTML 块** (G8) | 现在原样显示成等宽灰字。先做有限子集，不引入 WebView，也不用 `NSAttributedString(html:)`（它走 WebKit，只能在主线程）。候选子集：`<!-- 注释 -->` 隐藏；`<br>`；`<img src width>`；`<a href>`；`<kbd>`、`<sub>`、`<sup>`；`<p align="center">` 居中；`<details><summary>` 折叠。其他标签仍按现在的方式原样显示。行内 HTML（swift-markdown 的 `InlineHTML`）一并处理。具体子集做之前再确认。 |
| **2.1.9 数学公式** | `$…$` 行内、`$$…$$` 块级。swift-markdown 不解析公式，要在文本层识别：代码块和行内代码里不识别；行内 `$` 要求开头后不是空白、结尾前不是空白且后面不是数字，避免把「$5 和 $10」当公式。渲染不用 WebView，需要原生排版 LaTeX 的库，候选是 SwiftMath（CoreText，MIT）——**未验证**它的 macOS 支持、公式覆盖面和体积。静态链接会同时进 App 和两个扩展（G17），也要核对它的隐私清单要求。编辑区的源码着色是否给 `$` 着色，到时再定。 |

2.1.5 是重点，iOS 版的开合衔接也要用它的行号映射（见下面「iOS / iPadOS 版」）。如果拖得太久，数学公式最先往后放（2.2）。

测试：`ParserTests` 加公式、HTML、行内图片用例；`ReaderRendererTests` / `ReaderPiecesTests` 覆盖新块在增量更新里的 `rendersSame`；`SnapshotTests` 补快照；`PerfProbe` 复查 160KB 文档的增量更新耗时不退化；Quick Look 扩展手动看一遍。编辑区的任何改动都不能干扰输入法组字（v1.1 回归过）。

### iOS / iPadOS 版（规划中，未开始）

2026-10-24 与用户讨论定下方向。Mac 2.1 发布之后开始。下面都还没验证过，API 名字来自 Apple 的 Tech Talk 和开发者论坛汇总，写代码前要再对一遍 API 文档。

**定下的事**

- 原生 iOS 外壳 + 共用核心，不用 Mac Catalyst（Mac 版已经是原生 AppKit）。
- 最低 iOS / iPadOS 26，可以直接用 Liquid Glass。iPhone Duo 专用 API 用 `#available(iOS 27.1, *)` 判断。
- 自动实时保存（`DocumentGroup` 默认行为），和 Mac 一致。
- 在现有 App Store 记录（6821136481）上加 iOS 平台，Bundle ID 相同，通用购买。免费。首发版本号和 Mac 当时的版本对齐。
- 环境：Xcode 27.1 自带 iPhone Duo 模拟器，Device Hub 可以模拟开合、旋转、半折。

**主要难点：阅读区**

`ReaderRenderer` 用 `NSTextBlock` / `NSTextTable` 画代码块、引用、标题线、分割线和表格，这两个只有 macOS 有。
iOS 上的思路：渲染器先产出平台无关的块描述（自定义属性标出「代码块 / 引用第 N 层 / 表格」），两个后端各自落地——
Mac 继续用 `NSTextBlock`（TextKit 1）；iOS 用 TextKit 2 的 `UITextView`，自定义 `NSTextLayoutFragment` 画底色和边框，
表格做成 attachment 视图（`NSTextAttachmentViewProvider`），表格里的文字不能和正文连着选。要先做原型。

**代码现状**（核心约 5100 行）

| 类别 | 内容 | 做法 |
| :-- | :-- | :-- |
| 平台无关 | 解析器、`MarkdownBlock`、`MarkdownEditing`、TOC、字数统计 | 直接用 |
| 只用到颜色 / 字体 | `AttributedStringBuilder`、`NativeSyntaxHighlighter`、`MarkdownSourceHighlighter`、`ReaderPieces` | 加 `PlatformColor` / `PlatformFont` 类型别名。动态颜色仍要用共享的静态对象 |
| AppKit 专用 | `ReaderRenderer`、阅读视图、编辑器、行号栏、`DocumentPrinter`、`FolderAccess`、`FileMonitor` | iOS 上另写 |

**阶段**

| 项 | 内容 |
| :-- | :-- |
| **i.0 前置** | Mac 2.1.5 的块行号映射；2.1.6 CJK 软换行 |
| **i.1 核心拆分** | 平台无关部分抽成独立模块；渲染器拆成块描述 + 两个后端；CI 加 iOS 模拟器构建 |
| **i.2 阅读区原型** | 在 iOS 上验证：代码块 / 引用的底色与边框、表格、跨块选择、复选框点击、160KB 文档的增量更新耗时 |
| **i.3 iPhone** | `DocumentGroup` + 「文件」App；`UITextView`（TextKit 2）编辑器；键盘上方的 Markdown 符号栏；快捷格式 / 续写 / 缩进复用 `MarkdownEditing`，组字中（`markedTextRange` 不为空）一律不介入 |
| **i.4 iPad** | 大纲侧边栏；外接键盘快捷键和 iPadOS 26 菜单栏（复用 `.commands`）；多窗口；指针 |
| **i.5 iPhone Duo** | 见下表 |
| **i.6 收尾** | iOS 的 Quick Look 预览和缩略图扩展；打印 / 导出 PDF / 分享；商店截图 |

平台差异：热重载用 `NSFilePresenter`（iCloud 文件只能这样收到外部修改），不用目录监听；
文件夹授权改用文件夹选择器拿 security-scoped bookmark；粘贴 / 拖入图片照旧存 `assets/`。

**iPhone Duo**

已知：外屏 5.4 英寸，size class 和普通 iPhone 一样；内屏 7.6 英寸，接近方形，水平、垂直都是 regular，不遵守 App 声明的方向。
系统提供合页状态和角度（`onHingeChange` / `UIHingeInteraction`）、避开折痕的布局（`ArrangementView` / `UIArrangementViewController`、`ReservedRegion`），
和别的 App 并排的 Split View。不支持台前调度。普通 App 不能单独在外屏上画东西。没有单一的「姿态」值，要从合页状态、角度、方向、size class 推断。
布局用 size class，不用设备型号或方向判断。

思路是「折叠状态即模式」：

| 姿态 | 样子 |
| :-- | :-- |
| 合上（外屏） | 以阅读为主，和普通 iPhone 一样。点编辑进入全屏编辑器 |
| 打开（内屏） | 默认左边编辑、右边预览，分界正好落在合页上，折痕不压文字 |
| 开合过渡 | 合上时阅读区停在编辑时光标所在的块；打开时编辑器光标回到合上前在读的位置。用 2.1.5 的行号映射。焦点、选区、输入法组字在开合时不能丢，要专门测 |
| 桌面姿态（下半平放） | 打字时软键盘在下半，编辑器在上半。只读时上半大字阅读，下半是大纲和自动滚动速度（讲稿、菜谱） |
| 书本姿态（竖握半开） | 两页对开阅读。TextKit 2 一个布局管理器只有一个文本容器，分页难，列为实验项，先做原型 |
| 和别的 App 并排 | 支持从 Safari 等拖入文字、链接、图片；图片存 `assets/` |

不做：用合页角度做翻页动画之类的效果；外屏显示（系统不允许）。

### 暂不排期

- 核心库改动态框架（G17）；代码高亮改词法分析（G10）。
- 手动保存、定时保存（原 2.1.1–2.1.4，2026-10-24 取消，原因见 v2.1）。
- 图片点击查看（G8 的一部分）。
- 编辑器当前行整行高亮（需要换掉 `scrollableTextView()`，v1.2 试过会冲突）；括号自动配对（易与输入法冲突）。
- RTL 审查、更多语言（`ja` / `ko` / `de` / `fr`）。
- Markdown 方言开关（脚注、定义列表、`[[wiki]]` 链接）。

---

## 10. 术语

| 词 | 指 |
| :-- | :-- |
| **块 / block** | `MarkdownBlock` 枚举的一个 case，渲染成属性串里的一个或多个段落 |
| **排版参数 / ReaderStyle** | 字号、行距、版心、字体；渲染器的输入，来自偏好设置 |
| **锚点 / anchor** | 标题的稳定 id（`heading-N`），供 TOC 点击滚动与 URL 片段定位 |
| **回灌 / write-back** | 编辑器把外部对 `document.text` 的变更同步进 `NSTextView`（严格避开输入法组字与正在编辑态） |
| **本地化守卫** | `HardcodedStringGuard` 测试：`Sources/` 里（注释、`#if DEBUG`、`Strings.swift` 除外）不得出现含中日韩字符的字符串字面量 |
