# BilingualReader for iPhone

一个面向中英双语经典著作的原生 iPhone 阅读器（SwiftUI + UIKit 桥接，零第三方依赖），内置《The Conquest of Happiness / 幸福之路》四格式测试样本，并支持直接同步 [`litchifox/bilingual-books`](https://github.com/litchifox/bilingual-books) GitHub 书库。

## 核心功能

1. **结构化 JSON 原生阅读器（默认主模式）**
   - 完整解析 `book.json`（`{id, type, en, zh, footnotes, attribution}` 与 `parts`/`chapters`/`footnotes`）。
   - 一键切换 **双语 / 纯英 / 纯中**，切换时自动锚定当前段落位置。
   - **点词查词**：桥接 UIKit `UITextView` + Apple `NaturalLanguage` 分词，点击英文或中文词条直接呼出系统词典 `UIReferenceLibraryViewController`。
   - **排版定制**：字体组合（英衬中黑 / 经典衬线 / 现代黑体 / 护眼圆体）、基础字号（13–26pt）、**中英字号比例**（0.80x–1.20x）、行距、白/纸/暗三套主题。
   - 分编目录跳转、原书双语脚注弹窗与阅读进度持久化。
2. **预编译 HTML & 本地 EPUB 3 阅读器**
   - **预编译 HTML**：通过 `WKWebView` 渲染并隐藏网页重复工具栏，由原生工具栏双向联动调用 `setReadingMode` / `setTheme` / `setFontSize`，同步目录锚点与阅读进度。
   - **EPUB 3**：内置基于系统 `Compression` 框架的纯 Swift ZIP 解压器与 `XMLParser`（支持 `container.xml`、`content.opf`、`nav.xhtml` 与 `toc.ncx`），支持导入与阅读任意本地 `.epub`。
3. **双语 Markdown 查看器**
   - 支持直接导入与渲染 `.md` 文件，一键切换 **阅读视图 / 源码视图**（源码视图支持行号、关键词搜索与复制）。
4. **双语语音朗读（TTS）**
   - 基于系统 `AVSpeechSynthesizer` + `AVAudioSession`（支持后台播放与锁屏/AirPods 控制），零第三方依赖。
   - 支持 **英中交替 / 仅英文 / 仅中文** 三种朗读模式、0.70x–1.50x 语速调节、系统增强/高音质中英文音色选择与睡眠定时（15/30/60 分钟或本章后停止）。
   - 朗读时高亮当前英文/中文段落并自动滚动跟随，支持长按任意段落「从本段开始语音朗读」以及章末自动连播下一章。
5. **GitHub 书库一键同步**
   - 默认对接 `litchifox/bilingual-books`（`main` 分支，可在书架右上角设置中修改仓库或填写可选 Token）。
   - 通过单次 GitHub Git Trees API（支持 `ETag` 增量校验）自动扫描仓库下所有 `<book-slug>/dist/book.json`、`*.html`、`*.epub` 与 `*-Bilingual.md`；新翻译的书推送到仓库后，在手机书架下拉或点击刷新即可自动同步阅读。

## 编译与运行

```bash
# 如需在增删 Swift 文件后重新生成工程
python3 scripts/generate_xcodeproj.py

# 使用 Xcode 编译 iOS 模拟器版本
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project BilingualReader.xcodeproj \
  -scheme BilingualReader \
  -sdk iphonesimulator \
  -configuration Debug \
  build
```
