# BilingualReader for iPhone

一个面向中英双语经典著作的原生 iPhone 阅读器（SwiftUI + UIKit 桥接，零第三方依赖），内置《The Conquest of Happiness / 幸福之路》四格式测试样本，并支持直接同步 [`litchifox/bilingual-books`](https://github.com/litchifox/bilingual-books) GitHub 书库。

## 核心功能

1. **结构化 JSON 原生阅读器（默认主模式）**
   - 完整解析 `book.json`（`{id, type, en, zh, footnotes, attribution}` 与 `parts`/`chapters`/`footnotes`）。
   - 一键切换 **双语 / 纯英 / 纯中** 与 **上下滚动 / Kindle 式左右翻页**，切换时自动锚定当前段落位置。
   - **全书检索**：毫秒级中英文全文搜索，支持命中片段高亮与一键跳转对应章节段落。
   - **点词查词**：桥接 UIKit `UITextView` + Apple `NaturalLanguage` 分词，点击英文或中文词条直接呼出系统词典 `UIReferenceLibraryViewController`。
   - **排版定制**：字体组合（英衬中黑 / 经典衬线 / 现代黑体 / 护眼圆体）、基础字号（13–26pt）、**中英字号比例**（0.80x–1.20x）、行距、白/纸/暗三套主题。
   - 分编目录跳转、原书双语脚注弹窗与阅读进度持久化。
2. **预编译 HTML、EPUB 3 & 原生 PDF 阅读器**
   - **预编译 HTML**：通过 `WKWebView` 渲染并隐藏网页重复工具栏，由原生工具栏双向联动调用 `setReadingMode` / `setTheme` / `setFontSize`，同步目录锚点与阅读进度。
   - **EPUB 3**：内置基于系统 `Compression` 框架的纯 Swift ZIP 解压器与 `XMLParser`（支持 `container.xml`、`content.opf`、`nav.xhtml` 与 `toc.ncx`），支持上下滚动与 **CSS Multi-Column 左右翻页**，支持导入与阅读任意本地 `.epub`。
   - **PDF 阅读器**：基于系统 `PDFKit`，支持连续滚动 / 左右单页翻页切换、PDF 大纲目录、全文搜索、页码进度持久化、书签与暖纸/深暗护眼滤镜，并支持按需下载 GitHub 仓库中的 `source/*.pdf` 底本。
3. **双语 Markdown & AsciiDoc 查看器**
   - 支持直接导入与渲染 `.md` / `.adoc` 文件（并自动发现 GitHub 仓库中的 `*-Bilingual.md` 与 `*-Bilingual.adoc`），一键切换 **阅读视图 / 源码视图**（源码视图支持行号、关键词搜索与复制），阅读视图支持双语过滤、点词查词、脚注弹窗与语音朗读。
4. **双语语音朗读（TTS）**
   - 基于系统 `AVSpeechSynthesizer` + `AVAudioSession`（支持后台播放与锁屏/AirPods 控制），零第三方依赖。
   - 支持 **英中交替 / 仅英文 / 仅中文** 三种朗读模式、0.70x–1.50x 语速调节、系统增强/高音质中英文音色选择与睡眠定时（15/30/60 分钟或本章后停止）。
   - 朗读时高亮当前英文/中文段落并自动滚动跟随，支持长按任意段落「从本段开始语音朗读」以及章末自动连播下一章。
5. **全格式书签、划线、笔记与 Markdown 导出**
   - JSON、AsciiDoc、EPUB 3 与 PDF 均支持四色划线高亮与写笔记（PDF 使用原生 `PDFAnnotation`，EPUB 使用 DOM `<mark>` 持久化还原）；全格式统一支持书签收藏、跳转与一键导出/分享标准 Markdown 笔记。
6. **书架封面、收藏、分类筛选与阅读统计**
   - 自动提取 PDF 首页缩略图与 EPUB 封面图，未含封面时按书目自动生成多色系精装书脊封面；支持左滑/长按星标收藏、自定义分类筛选与书名/作者检索。
   - 内置 `ReadingStatsStore` 自动统计今日阅读时长、连续阅读天数（Streak）、最近 7 天趋势柱状图与单书累计阅读时长。
7. **离线优先保障、离线备份恢复、精确续读与 GitHub 书库同步**
   - 默认对接 `litchifox/bilingual-books`（`main` 分支，支持 `ETag` 与 SHA 增量校验；可选 Token 安全存储于系统 Keychain）；已缓存书籍始终优先离线秒开，远端更新后台静默拉取。
   - 支持冷启动自动续读上次打开的书籍，并精确到段落内字符偏移（`charOffset`）；统一防抖进度落盘与退后台立即保存；跨零点阅读统计精确拆分。
   - 内置 **离线备份与智能合并恢复**（书架收藏/分类、阅读进度、书签、划线笔记、统计与排版设置一键导出为脱敏 JSON，可存至 iCloud Drive / 文件 App 跨设备或重签恢复）。

## 编译与运行

```bash
# 本地真机签名可选覆盖（不会进入 Git，重跑 generate_xcodeproj.py 后自动保留）
cp Config/Local.xcconfig.example Config/Local.xcconfig

# 如需在增删 Swift 文件后重新生成工程
python3 scripts/generate_xcodeproj.py

# 使用 Xcode 编译 iOS 模拟器版本
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project BilingualReader.xcodeproj \
  -scheme BilingualReader \
  -sdk iphonesimulator \
  -configuration Debug \
  build

# 本地一键打包未签名 .ipa（供 SideStore / AltStore / Sideloadly / TrollStore 自签安装）
./scripts/build_unsigned_ipa.sh
# 产物位于 build/ipa/BilingualReader-<version>-unsigned.ipa 与 .sha256
```

## GitHub Actions 自动发布未签名 IPA

已内置 [.github/workflows/release-unsigned-ipa.yml](.github/workflows/release-unsigned-ipa.yml)：
- **打 Tag 自动发 Release**：
  ```bash
  git tag v1.0.0 && git push origin v1.0.0
  ```
  Actions 将在 `macos-15` 上构建 `arm64` Release 未签名 `.ipa`，自动上传 Workflow Artifact 并创建带 `.ipa` 和 `.sha256` 附件的 GitHub Release。
- **手动触发构建**：在 GitHub 仓库 `Actions → Release Unsigned IPA → Run workflow` 中随时构建并下载 `.ipa` 产物。

## 项目结构

```text
BilingualReader/
├── App/                      # 应用入口与导航协调（BilingualReaderApp）
├── Core/
│   ├── Models/               # 领域模型（书籍结构、书架条目、设置、进度、标注、语音、EPUB/AsciiDoc AST）
│   ├── Parsing/              # 解析器（EPUB / ZIP / Markdown / AsciiDoc）
│   ├── Persistence/          # 本地持久化与备份（LibraryStore/、ProgressStore、AnnotationStore、ReadingStatsStore、KeychainStore、BackupService）
│   ├── Services/             # 业务服务（GitHubLibraryService、Library/ 导入同步与元数据服务、Speech/ 朗读状态与引擎）
│   └── Utilities/            # 纯文本与通用工具（SpeechTextCleaner）
├── DesignSystem/             # 主题调色板、字体/高亮 UI 扩展、排版工厂与行内标记渲染（单向依赖 Core）
├── Features/
│   ├── Library/              # 书架、书卡、分类与仓库/备份设置、阅读统计
│   ├── Readers/
│   │   ├── JSON/             # 结构化 JSON 主阅读器、分页引擎、全文检索、目录与段落行
│   │   ├── EPUB/             # EPUB 3 阅读器与 ViewModel
│   │   ├── PDF/              # 原生 PDFKit 阅读器、大纲与搜索弹窗
│   │   ├── HTML/             # 预编译 HTML 阅读器
│   │   ├── Markdown/         # 双语 Markdown 阅读器与节点视图
│   │   ├── AsciiDoc/         # 双语 AsciiDoc 阅读器与节点视图
│   │   └── Shared/           # 跨格式共享阅读组件（底部栏、设置/脚注/标注弹窗、源码视图、划词工具栏等）
│   └── Speech/               # 朗读控制条、语音设置与高音质音色下载引导
├── UIKitBridges/             # UIKit / WebKit 桥接（InteractiveTextView、ReaderWebView + Scripts、SystemDictionarySheet）
└── Resources/                # Assets.xcassets 与内置双语样书
```
