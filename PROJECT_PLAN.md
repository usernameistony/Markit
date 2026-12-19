# Markit · 项目计划（PROJECT_PLAN）

2026-11-15 从 `SPEC.md`（原 `PROJECT_SPEC.md`）第 9 节原样移来。现状和设计见 [SPEC.md](SPEC.md)，决定和原因见 [DECISIONS.md](DECISIONS.md)。

## 路线图（Roadmap）

### v1.2 — ✅ 导出 PDF / 打印、外部修改热重载、字符串收敛（见 [Release v1.2.0](https://github.com/usernameistony/Markit/releases/tag/v1.2.0)）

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

### v1.4 — ✅ 编辑体验（随 [Release v1.5.0](https://github.com/usernameistony/Markit/releases/tag/v1.5.0) 发布，没有单独的 1.4.0）

| 项 | 落地内容 |
| :-- | :-- |
| **1.4.1 快捷格式** ✅ | 「格式」菜单：`⌘B` 加粗、`⌘I` 斜体、`⇧⌘K` 行内代码、`⌘K` 链接。有选区时包裹、再按一次取消；无选区时插入一对标记。`***x***` 能正确区分加粗与斜体。命令经响应链发给当前编辑器，阅读区、查找栏不受影响。 |
| **1.4.2 列表续写** ✅ | 回车续 `-` `*` `+` / `1.` `1)`（序号 +1）/ 任务项（新项未勾选）；光标在正文中间时后半段带到新项；空项上回车清掉标记。分割线、围栏代码块里不介入。 |
| **1.4.3 Tab 缩进** ✅ | 光标在列表项上或选区跨多行时，`Tab` / `⇧Tab` 整行加减 4 个空格（对 `- ` 与 `1. ` 都是合法嵌套）；其他情况仍插入制表符。 |
| **1.4.4 源码着色修正** ✅ (原 G11) | 原 G11 的「围栏只染 ``` 行」描述有误：实测围栏整块本来就会着色。真正的问题是 `**粗**` 被斜体规则匹配成斜体色，已修；行内代码里的标记不再着色；token 按位置排序，排版时只取落在该段的 token。160KB 文档整篇重扫约 19ms，所以没有做增量重扫，只把重扫延迟从 120ms 降到 60ms。 |
| **1.4.5 粘贴 / 拖入图片** ✅ | 编辑器改用 `MarkdownTextView`（`NSTextView` 子类，仍由 `scrollableTextView()` 创建，保持 TextKit 2）接管粘贴与拖放。图片存到 `<文档目录>/assets/`，文件名「文档名-时间」，同名顺延不覆盖，插入 `![](assets/…)`。插入前弹说明窗，带「不再显示」（只在选「插入」时记住；偏好设置里可重新打开）。未保存的文档提示先保存。粘贴板同时有文字时（Excel、网页）仍按文字粘贴。 |

实现上，快捷格式 / 续写 / 缩进的规则都在 `MarkdownEditing`（文本 + 选区 → 一次替换），编辑器用 `shouldChangeText` 应用，保证一次撤销；输入法组字时一律不介入。

### v1.5 — ✅ 性能与热重载（见 [Release v1.5.0](https://github.com/usernameistony/Markit/releases/tag/v1.5.0)）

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
没改的：Bundle ID（`com.mdpreview.app`）、工程 / target / scheme 名、`MDPreviewCore` 模块名、本文档其余部分的叫法。GitHub 仓库名 2026-12-19 已改成 `Markit`（见 D-010）。

| 项 | 状态 |
| :-- | :-- |
| **2.0.1 沙盒** ✅ | 主 App 开 App Sandbox：用户选择的文件读写、app-scope bookmark、网络客户端、打印（`Sources/App/MDPreview.entitlements`，在 `project.yml` 里声明）。 |
| **2.0.2 文件夹授权** ✅ | 沙盒里只能访问打开的那个文件。`FolderAccess` 让用户在打开面板里选中文档所在文件夹（或其上级），存成 security-scoped bookmark，启动时恢复。用在三处：文档有本地图片时窗口顶部的提示条、点击指向本地文件的链接、粘贴图片写 `assets/`。设置里「文件夹访问」可查看、移除（只在沙盒版显示）。不在沙盒里时不做任何事。已在真实沙盒构建里验证：授权后图片显示、链接能打开、重启后授权仍在。 |
| **2.0.3 监听回退** ✅ | 沙盒里打不开文档所在目录，`FileMonitor` 在文件被删后改为每秒检查一次。 |
| **2.0.4 商店字段** ✅ | `Info.plist`：`LSApplicationCategoryType`（productivity）、`ITSAppUsesNonExemptEncryption = false`。 |
| **2.0.5 隐私清单** ✅ | `Sources/PrivacyInfo.xcprivacy` 打进 App 和两个扩展：不跟踪、不收集数据；required-reason API：`UserDefaults`（CA92.1）、`stat` / `fstat`（3B52.1）。依赖库没有用到这类 API。 |
| **2.0.6 隐私政策** ✅ | `docs/PRIVACY.md` / `docs/PRIVACY.zh-Hans.md`，README 链接。 |
| **2.0.7 开发者账号** ✅ | 账号已开通（2026-10-09），Team ID 写进 `project.yml`。Bundle ID 保持 `com.mdpreview.app`，App Store Connect 记录已建（Apple ID 6821136481）。Developer ID 等四张签名证书都已在钥匙串里。 |
| **2.0.8 归档上传** ✅ | 已实跑，2.0.0（build 2）已上传。`archive_app_store.sh`：`xcodebuild archive` + `-exportArchive`（app-store-connect，自动签名），产物在 `/tmp`，导出 `.pkg`；`--upload` 直接上传。`package_app.sh`：有 Developer ID 证书时用它签名，存过 `notarytool` 凭据时自动公证并 staple；都没有时仍是 ad-hoc。版本号已改 2.0.0。 |
| **2.0.9 商店资料** ✅ | 已做，2026-10-10 提审：截图（2880×1800，中英文）、中英文描述和关键词、隐私问卷选「不收集数据」、年龄分级、价格（免费）。2026-10-16 加上全部销售地区。 |
| **2.0.10 发布** | 审核 2026-10-16 通过并上架；`v1.6-sandbox` 当天合并进 main（合并提交 32cc933）并推送，隐私政策提审前已先推到 main。**还没做**：`v2.0.0` tag 和 GitHub Release。 |

`package_app.sh` 打的本地 DMG 也开沙盒，和 App Store 版用同一份构建，签 App 时带上 `MDPreview.entitlements`。

还要确认：从 1.5（没开沙盒）升级到 2.0 后，偏好设置在 `~/Library/Preferences`，沙盒版读的是容器里的那份，字体、主题等设置可能回到默认值。要在真实升级场景里验证；如果确实丢失，用 `container-migration.plist` 迁移。

### v2.1 — 分屏同步、更完整的渲染（开发中，本地分支 `v2.1`）

2026-10-10 与用户讨论定下范围，2026-10-24 去掉保存一组。2.0.0 已上架，2.1 从 main 切新分支。
2026-12-19 定走路径 A（D-011）：2.1.5 同步滚动、2.1.6 CJK 软换行、2.1.7 行内图片、2.1.8 HTML 块子集；2.1.9 数学公式拖久了放 2.2；预览窗口里直接编辑（实时渲染）不进 2.1。
下面每一项都还没验证过，「做法」是思路，不是已经确认的实现。

2.1.1–2.1.4（手动保存、定时保存、崩溃恢复、「未保存」提示）2026-10-24 取消，编号空着不复用。
原因：iOS 上 `DocumentGroup` 没有关掉自动写盘的开关，手动保存要自己管草稿、后台被杀和离开文档的确认，代价大；
两个平台都保持系统默认的就地自动保存，行为一致。需要回退时用系统的「复原到 → 浏览所有版本」。

**分屏**

| 项 | 内容 |
| :-- | :-- |
| **2.1.5 同步滚动** ✅ | 2026-12-19 已做（v2.1 分支），还没在真实 App 里手动验证。解析时给每个顶层块记源码行（`ParsedDocument.blockLines`，与 `blocks` 并列，不进 `MarkdownBlock`）；编辑区按 TextKit 2 排版段落（一段一个源码行）换算「行 ↔ y」，阅读区按块的上下边界在块内按行比例插值，块之间的空行对到块边界。`ScrollSyncController` 只让用户的滚动（滚轮 / 触控板含惯性、拖滚动条）驱动另一边，程序触发的滚动不回传；一边滚到底另一边也到底；大纲跳转后编辑区跟上。顺手做了：打字时阅读区把光标所在行对到与编辑区相同的高度；单击阅读区正文把编辑区光标移到对应行（不抢焦点）。输入法组字时不动编辑区。偏好「分屏时同步滚动」（`split.syncScroll`），默认开。测试在 `ScrollSyncTests`；`PerfProbe` 新增换算耗时（160KB：每次滚动约 0.2 / 1.5 毫秒）。 |

**阅读区渲染**（`ReaderRenderer` 同时给 Quick Look 预览和缩略图用，这三项都会影响到它们；Quick Look 扩展没有网络权限，G16）

| 项 | 内容 |
| :-- | :-- |
| **2.1.6 CJK 软换行** ✅ | 2026-12-19 已做（v2.1 分支）。规则见 D-012：两边都是 CJK（汉字、假名、全角标点、`“” ‘’ … —`）时去掉软换行，谚文、数字、拉丁字母一侧保留空格。`AttributedStringBuilder.joinInlines` 拼接兄弟行内节点时按已拼好的前后字符判断，所以加粗、链接等嵌套节点也适用。测试在 `ParserTests` 的「CJK 软换行」，手动快照 `reader-cjk-softbreak.png`。Quick Look 共用这段代码，待手动看。 |
| **2.1.7 行内图片** (G8) ✅ | 2026-12-19 已做（v2.1 分支）。规则见 D-014。解析时段落里的图片变成一个 U+FFFC 占位字符，带自定义属性 `MDInlineImageKey`（source、alt、宽度）；`ReaderRenderer.inline` 把它换成 `FittingImageAttachment`（宽度上限是行宽，原点 y = 0 即底边贴基线），alt 写进图片的无障碍描述和悬停提示；加载、失败占位、`RemoteImageCache` 与块级图片共用 `loadImage`。只有一张图的段落仍是图片块（带 alt 说明文字）。外层链接（徽章写法 `[![](…)](…)`）保留。`containsImage` / `containsLocalImage` 也看段落、标题、表格单元格里的行内图片，远程图加载完只重渲染这些块，文件夹授权提示条也认它们。标题里的图片在大纲里显示 alt。测试在 `InlineImageTests`。 |
| **2.1.8 HTML 块** (G8) ✅ | 2026-12-19 已做（v2.1 分支），子集见 D-013。手写的小标签扫描器 `HTMLSubset`，不用 WebView、不用 `NSAttributedString(html:)`。行内 HTML（swift-markdown 把开、关标签各给成一个 `InlineHTML` 节点）：注释隐藏，`<br>` 换行，`<kbd>` 按行内代码样式，`<sub>` / `<sup>` 缩小并偏移基线，`<a href>` 给中间内容加链接，`<img src width alt>` 变成行内图片；子集外的标签仍原样灰字。HTML 块：只有注释时不显示；全部标签都在子集里（另认 `<p>`，`align="center"` / `right` 生效）时按 HTML 空白规则转成段落；有子集外标签时整块原样显示。`<details><summary>`：解析器把开头的 HTML 块、中间的 Markdown 块和单独一行的 `</details>` 合成一个可折叠块（支持嵌套、`open` 属性，没有 `<summary>` 时摘要是「详细信息」；找不到结束标签时不成组）；阅读区点摘要行展开 / 收起，状态按「摘要文字 + 第几次出现」记住，编辑文字后保持，不写回文件；打印、Quick Look 按源码里的状态。里面的标题不进大纲。测试在 `HTMLSubsetTests`。 |
| **2.1.9 数学公式** | `$…$` 行内、`$$…$$` 块级。swift-markdown 不解析公式，要在文本层识别：代码块和行内代码里不识别；行内 `$` 要求开头后不是空白、结尾前不是空白且后面不是数字，避免把「$5 和 $10」当公式。渲染不用 WebView，需要原生排版 LaTeX 的库，候选是 SwiftMath（CoreText，MIT）——**未验证**它的 macOS 支持、公式覆盖面和体积。静态链接会同时进 App 和两个扩展（G17），也要核对它的隐私清单要求。编辑区的源码着色是否给 `$` 着色，到时再定。 |
| **2.1.10 点图片看大图** ✅ | 2026-12-19 加进 2.1 并做完（D-016，v2.1 分支；原在「暂不排期」）。点阅读区里的图片（块级和段落里的，链接里的除外，那些点了走链接）在阅读区上盖一层几乎不透明的深色浮层 `ImageLightbox`：放不下时缩到适合大小；放得下时按屏幕像素 1:1 显示（72 dpi 的图在 Retina 屏上若按 1 像素 = 1 点会被放大成 2×2 而发软），但不小于 400 点、不超过 1 像素 = 1 点（小图不放大）；双指缩放、`+` / `-` 键缩放、`0` 键回到适合大小；`Esc`、空格、点图片外的空白或右上角按钮关闭；有 alt 时在下方显示。「减少动态效果」下不做淡入淡出。App 阅读区里的图片带手形光标（`ReaderRenderer.interactiveImages`），Quick Look、打印不带。测试在 `ImageLightboxTests`。2026-12-19 项目负责人在测试版里手动看过，通过。 |

2026-12-19 另做：阅读区 H1 / H2 标题下方不再画分隔线（D-015，v2.1 分支）。

2.1.5 是重点，iOS 版的开合衔接也要用它的行号映射（见下面「iOS / iPadOS 版」）。如果拖得太久，数学公式最先往后放（2.2）。

测试：`ParserTests` 加公式、HTML、行内图片用例；`ReaderRendererTests` / `ReaderPiecesTests` 覆盖新块在增量更新里的 `rendersSame`；`SnapshotTests` 补快照；`PerfProbe` 复查 160KB 文档的增量更新耗时不退化；Quick Look 扩展手动看一遍。编辑区的任何改动都不能干扰输入法组字（v1.1 回归过）。

#### 2.1 开工任务单（2026-12-19 读代码后补，路径 A，见 D-011）

下面的落点已对照源码核对过；「建议」和「默认」是 Claude 的建议，Tony 没确认过，开工前可以改。

**顺序**：2.1.6 → 2.1.5 → 2.1.7 → 2.1.8。2.1.6 最小，先做，顺便熟悉解析和渲染；2.1.5 是重点；2.1.9 数学公式不在 2.1 范围。

**开工前定下的**（2026-12-19 Tony 确认）

1. CJK 软换行规则，见 D-012：前后两个字符都是 CJK（汉字、假名、全角标点）时去掉，其余保留空格；`“” ‘’ … —` 也算全角标点；谚文不算 CJK。
2. HTML 子集（2.1.8），见 D-013：注释隐藏、`<br>`、`<kbd>` / `<sub>` / `<sup>`、`<img src width>`、`<a href>`、`<p align="center">`；`<details><summary>` 最重（要折叠状态和点击交互），放到最后，赶不上就移到 2.2。
3. 行内图片（2.1.7），见 D-014：宽度上限等于版心宽度，图片底边贴文字基线，alt 文字作为无障碍描述。

**2.1.6 CJK 软换行** ✅（2026-12-19，见上表）

- 落点：`Engine/AttributedStringBuilder.swift`，`SoftBreak` 现在一律返回空格。用 swift-markdown 的兄弟节点取前后文字的末尾和开头字符判断。
- 测试：`ParserTests` 加中文、中英混排、中文接数字、列表项内、引用内的用例；`SnapshotTests` 补一张。Quick Look 共用这段代码，手动看一遍。
- 验收：「行程。↵数据」渲染成「行程。数据」；「中文↵English」仍保留空格。

**2.1.5 同步滚动** ✅（2026-12-19，见上表；下面是开工前的思路，实现时行号放在 `ParsedDocument.blockLines`）

- 行号放哪：在 `ParsedDocument` 里加一个并行数组（每个顶层块的起止行，0 基），**不要放进 `MarkdownBlock` 枚举**。枚举是 `Hashable`，`NativeReaderView` 里 `pieces.blocks == blocks` 会因行号变化变成不相等，`rendersSame` 的设计也是不比较行号。取行号的写法照 `parseListItem` 里的 `range.lowerBound.line - 1`，在 `parse(markdown:)` 的顶层循环里取 `child.range`。
- 阅读区一侧：`ReaderPieces` 已有每个块的字符起点（`starts`），加一个只读接口按块序号返回；字符位置转 y 用 `ReaderTextView.rect(forCharacterAt:)`。
- 编辑区一侧：TextKit 2，用 `textLayoutManager` 按行找 fragment 的 frame；`LineNumberRulerView` 已经做了「行 → y」，可参考。注意只碰 `textLayoutManager`，碰 `layoutManager` 会退回 TextKit 1。
- 联动：两个滚动视图各自已监听 `boundsDidChange`（`NativeEditorView.didScroll`、`NativeReaderView` 的 `boundsChanged`）。两边在 `MainDocumentView` 的 `.split` 里并列，共享状态放在这一层（一个小的 `@MainActor` 协调对象）。用户正在滚的一边驱动另一边；程序触发的滚动打标记，忽略紧接着的那一次 bounds 变化，避免来回抖。块内按行比例插值。
- 偏好：「同步滚动」开关，默认开；新键加进 `PrefKey`，界面文字走 `Localizable.xcstrings` 和 `L`（`HardcodedStringGuard` 会拦硬编码）。
- 顺手做：点阅读区跳到编辑区对应行；打字时阅读区跟到正在改的块。
- 验收：分屏下滚编辑区，阅读区里对应块的顶端和编辑区顶部那一行所在的块对齐，反向同理；图片、表格、代码块多的文档里不错位；不抖动；关开关后两边独立；输入法组字时不回写滚动。
- 测试：行号映射是纯函数，单测覆盖嵌套列表、引用、围栏代码块、setext 标题、HTML 块、空文档、末尾无换行；`MDP_PERF=1 swift test --filter PerfProbe` 复查 160KB 文档增量更新仍约 30 毫秒。

**2.1.7 行内图片** ✅（2026-12-19，见上表）

- 落点：`AttributedStringBuilder` 里 `Image` 现在返回「🖼️ [alt]」占位文字；`MarkdownASTParser.imageOnlyBlock` 对多图段落直接返回 nil。语义字符串里需要一个自定义属性带上 source 和 alt，渲染器转换时插 `NSTextAttachment`，复用 `ReaderRenderer.renderImage` 的加载、失败占位和 `RemoteImageCache`。
- 坑：`MarkdownBlock.containsImage` 只认 `.image` 块。含行内图片的段落也要算，否则远程图片加载完不会重渲染这个段落（增量更新的 `rerender(where:)` 靠它挑块）。`containsLocalImage` 同理，文件夹授权提示条也靠它。
- 验收：一段里多张图、图文混排都能显示；失败显示占位；远程图片加载完只重渲染含图的块；160KB 增量更新耗时不退化；Quick Look 里远程图显示占位（G16，接受）。

**2.1.8 HTML 块** ✅（2026-12-19，见上表）

- 落点：块级是 `MarkdownASTParser` 的 `.html(raw)` 和 `ReaderRenderer` 里 `.html` 一支（现在等宽灰字）；行内是 `AttributedStringBuilder` 里的 `InlineHTML`（现在灰字原样）。不用 WebView，不用 `NSAttributedString(html:)`。建议手写一个小的标签扫描器，只认子集内的标签，其余仍原样显示。
- 测试：`ParserTests` 加用例；`ReaderRendererTests` / `ReaderPiecesTests` 覆盖 `rendersSame`。

**通用注意**

- 编辑区的任何改动都不能干扰输入法组字（v1.1 回归过）。
- 不加依赖。新增界面文字走 `Localizable.xcstrings`（`en` + `zh-Hans`）。
- 在 Xcode 里构建会弄脏两个 `.xcstrings` 和共享 scheme，提交前 `git checkout --`；不要接受去掉 `nonisolated(unsafe)` 的 fix-it。
- 流程：2.1 分支 `v2.1`，推分支 → CI 绿 → 本地 `merge --no-ff` → push。`ci.yml` 已加上 `v2.1`。
- 提审前：版本号改 `2.1.0`（`project.yml` 的 `MARKETING_VERSION`，改后重跑 `xcodegen generate`）；`BUILD_NUMBER` 要比已上传的大；D-007 的商店网址；更新商店截图和「新增内容」；`MDP_PERF` 和 Quick Look 手动复查。

### iOS / iPadOS 版（规划中，未开始）

2026-10-24 与用户讨论定下方向。Mac 2.1 发布之后开始。下面都还没验证过，API 名字来自 Apple 的 Tech Talk 和开发者论坛汇总，写代码前要再对一遍 API 文档。

**定下的事**

- 原生 iOS 外壳 + 共用核心，不用 Mac Catalyst（Mac 版已经是原生 AppKit）。
- 最低 iOS / iPadOS 26，可以直接用 Liquid Glass。iPhone Duo 专用 API 用 `#available(iOS 27.1, *)` 判断。
- 自动实时保存（`DocumentGroup` 默认行为），和 Mac 一致。
- 在现有 App Store 记录（6821136481）上加 iOS 平台，Bundle ID 相同，通用购买。免费。首发版本号和 Mac 当时的版本对齐。
- 环境：Xcode 27.1 自带 iPhone Duo 模拟器，Device Hub 可以模拟开合、旋转、半折。

**主要难点：阅读区**

`ReaderRenderer` 用 `NSTextBlock` / `NSTextTable` 画代码块、引用、分割线和表格，这两个只有 macOS 有。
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
- 编辑器当前行整行高亮（需要换掉 `scrollableTextView()`，v1.2 试过会冲突）；括号自动配对（易与输入法冲突）。
- RTL 审查、更多语言（`ja` / `ko` / `de` / `fr`）。
- Markdown 方言开关（脚注、定义列表、`[[wiki]]` 链接）。
