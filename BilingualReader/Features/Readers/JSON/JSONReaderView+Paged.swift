import SwiftUI

extension JSONReaderView {
    // MARK: - Kindle-Style Paged Mode

    @ViewBuilder
    func pagedReaderContent(book: StructuredBook, chapter: BookChapter) -> some View {
        GeometryReader { geo in
            ZStack {
                TabView(selection: $currentPageIndex) {
                    ForEach(pagedChapters) { page in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 0) {
                                if page.includesHeader {
                                    if viewModel.currentChapterIndex == 0 {
                                        bookHeroHeader(book: book)
                                    }
                                    chapterHeader(book: book, chapter: chapter)
                                }

                                ForEach(page.items) { pageItem in
                                    blockRow(
                                        block: pageItem.block,
                                        enUTF16Offset: pageItem.enUTF16Offset,
                                        zhUTF16Offset: pageItem.zhUTF16Offset
                                    )
                                }

                                if page.index == pagedChapters.count - 1 {
                                    chapterFooterNav(chapter: chapter)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height - 8, alignment: .topLeading)
                            .background {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture { location in
                                        guard activeSelectionCount == 0 else { return }
                                        handlePagedAreaTap(x: location.x, width: geo.size.width)
                                    }
                            }
                        }
                        .tag(page.index)
                        .id("\(chapter.id)-page-\(page.index)")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .onAppear {
                repaginateFromPending(chapter: chapter, size: geo.size)
            }
            .onChange(of: geo.size) { _, newSize in
                guard abs(newSize.width - lastViewportSize.width) > 4 || abs(newSize.height - lastViewportSize.height) > 20 else { return }
                repaginateFromCurrent(chapter: chapter, size: newSize)
            }
            .onChange(of: chapter.id) { _, _ in
                repaginateFromPending(chapter: chapter, size: geo.size)
            }
            .onChange(of: paginationSignature) { _, _ in
                repaginateFromCurrent(chapter: chapter, size: geo.size)
            }
            .onChange(of: currentPageIndex) { _, newPage in
                guard newPage >= 0 && newPage < pagedChapters.count,
                      let firstItem = pagedChapters[newPage].items.first else { return }
                let lang = settings.readingMode == .zh ? "zh" : "en"
                let offset = settings.readingMode == .zh ? firstItem.zhUTF16Offset : firstItem.enUTF16Offset
                viewModel.recordVisibleBlock(firstItem.block.id, charOffset: offset, language: lang)
            }
            .onChange(of: viewModel.pendingScrollBlockId) { _, targetId in
                guard let targetId else { return }
                let idx = JSONPaginationEngine.pageIndex(
                    in: pagedChapters,
                    containing: targetId,
                    charOffset: viewModel.pendingCharOffset,
                    charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                    charOffsetFraction: viewModel.pendingCharOffsetFraction,
                    isChineseOffset: settings.readingMode == .zh
                )
                withAnimation(.easeInOut(duration: 0.22)) {
                    currentPageIndex = idx
                }
                viewModel.clearPendingScroll()
            }
            .onChange(of: speechManager.currentBlockId) { _, spokenBlockId in
                guard speechManager.isActive, let spokenBlockId else { return }
                viewModel.recordVisibleBlock(spokenBlockId)
                let idx = JSONPaginationEngine.pageIndex(in: pagedChapters, containing: spokenBlockId)
                if idx != currentPageIndex {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        currentPageIndex = idx
                    }
                }
            }
        }
    }

    private var paginationSignature: String {
        "\(settings.readingMode.rawValue)|\(settings.fontFamily.rawValue)|\(settings.baseFontSize)|\(settings.enToZhScale)|\(settings.lineSpacingMultiplier)"
    }

    private func repaginateFromPending(chapter: BookChapter, size: CGSize) {
        repaginate(
            chapter: chapter,
            size: size,
            anchorBlockId: viewModel.pendingScrollBlockId ?? viewModel.currentBlockId,
            anchorCharOffset: viewModel.pendingCharOffset ?? viewModel.currentCharOffset,
            anchorCharLanguage: viewModel.pendingCharOffsetLanguage ?? viewModel.currentCharOffsetLanguage,
            anchorCharFraction: viewModel.pendingCharOffsetFraction ?? viewModel.currentCharOffsetFraction
        )
        viewModel.clearPendingScroll()
    }

    private func repaginateFromCurrent(chapter: BookChapter, size: CGSize) {
        repaginate(
            chapter: chapter,
            size: size,
            anchorBlockId: viewModel.currentBlockId,
            anchorCharOffset: viewModel.currentCharOffset,
            anchorCharLanguage: viewModel.currentCharOffsetLanguage,
            anchorCharFraction: viewModel.currentCharOffsetFraction
        )
    }

    private func repaginate(
        chapter: BookChapter,
        size: CGSize,
        anchorBlockId: String?,
        anchorCharOffset: Int? = nil,
        anchorCharLanguage: String? = nil,
        anchorCharFraction: Double? = nil
    ) {
        guard size.width > 100 && size.height > 100 else { return }
        lastViewportSize = size
        let spec = JSONPaginationEngine.LayoutSpec(
            viewportWidth: size.width,
            viewportHeight: size.height,
            readingMode: settings.readingMode,
            fontFamily: settings.fontFamily,
            englishFontSize: settings.englishFontSize,
            chineseFontSize: settings.chineseFontSize,
            lineSpacingMultiplier: settings.lineSpacingMultiplier,
            paragraphSpacing: CGFloat(settings.paragraphSpacing),
            isFirstChapter: viewModel.currentChapterIndex == 0
        )
        let pages = JSONPaginationEngine.cachedPaginate(bookId: viewModel.bookId, chapter: chapter, spec: spec)
        pagedChapters = pages
        if viewModel.pendingLandOnLastPage {
            viewModel.pendingLandOnLastPage = false
            currentPageIndex = max(0, pages.count - 1)
        } else {
            let targetPage = JSONPaginationEngine.pageIndex(
                in: pages,
                containing: anchorBlockId,
                charOffset: anchorCharOffset,
                charOffsetLanguage: anchorCharLanguage,
                charOffsetFraction: anchorCharFraction,
                isChineseOffset: settings.readingMode == .zh
            )
            currentPageIndex = max(0, min(targetPage, pages.count - 1))
        }
    }

    func handlePagedAreaTap(x: CGFloat, width: CGFloat) {
        switch KindleTapZone.classify(x: x, width: width) {
        case .previousPage:
            turnToPreviousPage()
        case .nextPage:
            turnToNextPage()
        case .center:
            withAnimation(.easeInOut(duration: 0.2)) {
                chromeVisible.toggle()
            }
        }
    }

    func turnToPreviousPage() {
        if currentPageIndex > 0 {
            withAnimation(.easeInOut(duration: 0.2)) {
                currentPageIndex -= 1
            }
        } else if viewModel.hasPreviousChapter {
            viewModel.goToPreviousChapter(landOnLastPage: true)
        }
    }

    func turnToNextPage() {
        if currentPageIndex + 1 < pagedChapters.count {
            withAnimation(.easeInOut(duration: 0.2)) {
                currentPageIndex += 1
            }
        } else if viewModel.hasNextChapter {
            viewModel.goToNextChapter()
        }
    }

}
