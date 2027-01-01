import SwiftUI

extension JSONReaderView {
    // MARK: - Scroll Mode

    @ViewBuilder
    func scrollReaderContent(book: StructuredBook, chapter: BookChapter) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if viewModel.currentChapterIndex == 0 {
                        bookHeroHeader(book: book)
                    }

                    chapterHeader(book: book, chapter: chapter)
                        .id("chapter-top-\(chapter.id)")

                    ForEach(chapter.blocks) { block in
                        blockRow(block: block)
                            .id(block.id)
                    }

                    chapterFooterNav(chapter: chapter)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 84)
            }
            .scrollPosition(id: $scrolledBlockId, anchor: .top)
            .onChange(of: scrolledBlockId) { _, topId in
                guard let topId else { return }
                if topId == "chapter-top-\(chapter.id)", let firstId = chapter.blocks.first?.id {
                    viewModel.recordVisibleBlock(firstId)
                    return
                }
                guard chapter.blocks.contains(where: { $0.id == topId }) else { return }
                viewModel.recordVisibleBlock(topId)
            }
            .onChange(of: viewModel.pendingScrollBlockId) { _, targetId in
                guard let targetId,
                      chapter.blocks.contains(where: { $0.id == targetId }) else { return }
                let anchor = scrollAnchor(
                    forBlockId: targetId,
                    charOffset: viewModel.pendingCharOffset,
                    charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                    charOffsetFraction: viewModel.pendingCharOffsetFraction,
                    in: chapter
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(targetId, anchor: anchor)
                    }
                    viewModel.clearPendingScroll()
                }
            }
            .onChange(of: settings.readingMode) { _, _ in
                if let anchorId = viewModel.currentBlockId,
                   anchorId != chapter.blocks.first?.id {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(anchorId, anchor: .top)
                    }
                }
            }
            .onChange(of: speechManager.currentBlockId) { _, spokenBlockId in
                guard speechManager.isActive, let spokenBlockId else { return }
                viewModel.recordVisibleBlock(spokenBlockId)
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(spokenBlockId, anchor: .center)
                }
            }
            .onAppear {
                scrolledBlockId = nil
                if let targetId = viewModel.pendingScrollBlockId,
                   chapter.blocks.contains(where: { $0.id == targetId }) {
                    let anchor = scrollAnchor(
                        forBlockId: targetId,
                        charOffset: viewModel.pendingCharOffset,
                        charOffsetLanguage: viewModel.pendingCharOffsetLanguage,
                        charOffsetFraction: viewModel.pendingCharOffsetFraction,
                        in: chapter
                    )
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                        proxy.scrollTo(targetId, anchor: anchor)
                        viewModel.clearPendingScroll()
                    }
                }
            }
        }
        // Recreate ScrollView cleanly on every chapter switch so UIScrollView contentOffset & scrollbar reset to y = 0
        .id("\(chapter.id)-\(viewModel.scrollResetVersion)")
    }

    private func scrollAnchor(
        forBlockId blockId: String,
        charOffset: Int?,
        charOffsetLanguage: String?,
        charOffsetFraction: Double?,
        in chapter: BookChapter
    ) -> UnitPoint {
        let ratio: Double
        if let frac = charOffsetFraction, frac > 0 {
            ratio = frac
        } else if let charOffset, charOffset > 0,
                  let block = chapter.blocks.first(where: { $0.id == blockId }) {
            let refText = (charOffsetLanguage ?? (settings.readingMode == .zh ? "zh" : "en")) == "zh" ? block.zh : block.en
            let refLen = max(1, (refText as NSString).length)
            ratio = Double(charOffset) / Double(refLen)
        } else {
            return .top
        }
        if ratio >= 0.65 { return .bottom }
        if ratio >= 0.28 { return .center }
        return .top
    }

}
