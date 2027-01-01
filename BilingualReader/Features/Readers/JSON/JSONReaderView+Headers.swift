import SwiftUI

extension JSONReaderView {
    func bookHeroHeader(book: StructuredBook) -> some View {
        VStack(spacing: 8) {
            if settings.readingMode != .zh {
                Text(book.title.en)
                    .font(.system(size: settings.englishFontSize * 1.45, weight: .bold, design: .serif))
                    .foregroundStyle(palette.fgColor)
                    .multilineTextAlignment(.center)
            }
            if settings.readingMode != .en {
                Text(book.title.zh)
                    .font(.system(size: settings.chineseFontSize * 1.35, weight: .bold))
                    .foregroundStyle(palette.fgColor)
                    .multilineTextAlignment(.center)
            }
            Text("\(book.author.zh) · \(book.author.en)")
                .font(.subheadline)
                .foregroundStyle(palette.mutedColor)
                .padding(.top, 2)
            if let edition = book.edition, !edition.isEmpty {
                Text(edition)
                    .font(.caption)
                    .foregroundStyle(palette.mutedColor)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.borderColor)
        }
        .padding(.bottom, 18)
    }

    func chapterHeader(book: StructuredBook, chapter: BookChapter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let part = book.part(for: chapter.partId) {
                Text(settings.readingMode == .en ? part.en : (settings.readingMode == .zh ? part.zh : "\(part.en) · \(part.zh)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentColor)
                    .textCase(.uppercase)
            }
            if settings.readingMode != .zh {
                Text(chapter.title.en)
                    .font(.system(size: settings.englishFontSize * 1.32, weight: .bold, design: .serif))
                    .foregroundStyle(palette.fgColor)
            }
            if settings.readingMode != .en {
                Text(chapter.title.zh)
                    .font(.system(size: settings.chineseFontSize * 1.18, weight: .semibold))
                    .foregroundStyle(settings.readingMode == .bilingual ? palette.mutedColor : palette.fgColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.borderColor)
        }
        .padding(.bottom, 20)
    }

    func chapterFooterNav(chapter: BookChapter) -> some View {
        HStack(spacing: 12) {
            Button {
                viewModel.goToPreviousChapter()
            } label: {
                Label("上一章", systemImage: "chevron.left")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.secondaryBgColor, in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(!viewModel.hasPreviousChapter)
            .opacity(viewModel.hasPreviousChapter ? 1 : 0.4)

            Button {
                viewModel.goToNextChapter()
            } label: {
                HStack(spacing: 4) {
                    Text("下一章")
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(palette.accentColor)
            }
            .disabled(!viewModel.hasNextChapter)
            .opacity(viewModel.hasNextChapter ? 1 : 0.4)
        }
        .padding(.top, 20)
    }
}
