import AVFoundation
import XCTest
@testable import BilingualReader

final class SpeechAndGitHubTests: XCTestCase {
    func testGitHubTreeBookDiscovery() {
        let entries: [GitHubTreeResponse.Entry] = [
            .init(path: "README.md", type: "blob", sha: "000"),
            .init(path: "the-conquest-of-happiness/README.md", type: "blob", sha: "100"),
            .init(path: "the-conquest-of-happiness/TRANSLATION_BIBLE.md", type: "blob", sha: "101"),
            .init(path: "the-conquest-of-happiness/The-Conquest-of-Happiness-Bilingual.md", type: "blob", sha: "102"),
            .init(path: "the-conquest-of-happiness/The-Conquest-of-Happiness-Bilingual.adoc", type: "blob", sha: "107"),
            .init(path: "the-conquest-of-happiness/book.adoc", type: "blob", sha: "108"),
            .init(path: "the-conquest-of-happiness/dist/book.json", type: "blob", sha: "103"),
            .init(path: "the-conquest-of-happiness/dist/The-Conquest-of-Happiness-Bilingual.html", type: "blob", sha: "104"),
            .init(path: "the-conquest-of-happiness/dist/The-Conquest-of-Happiness-Bilingual.epub", type: "blob", sha: "105"),
            .init(path: "the-conquest-of-happiness/source/2015.222834.The-Conquest.pdf", type: "blob", sha: "106"),
            .init(path: "meditations/dist/book.json", type: "blob", sha: "201"),
            .init(path: "meditations/Meditations-Bilingual.md", type: "blob", sha: "202")
        ]

        let discovered = GitHubLibraryService.extractBooks(from: entries)
        XCTAssertEqual(discovered.count, 2)
        XCTAssertEqual(discovered[0].slug, "meditations")
        XCTAssertEqual(discovered[0].files[.json]?.sha, "201")
        XCTAssertEqual(discovered[0].files[.markdown]?.path, "meditations/Meditations-Bilingual.md")

        XCTAssertEqual(discovered[1].slug, "the-conquest-of-happiness")
        XCTAssertEqual(discovered[1].files.count, 6)
        XCTAssertEqual(discovered[1].files[.epub]?.sha, "105")
        XCTAssertEqual(discovered[1].files[.pdf]?.sha, "106")
        XCTAssertEqual(discovered[1].files[.asciidoc]?.sha, "107")
    }

    func testSpeechTextCleanerAndQueueBuilding() {
        let cleaned = SpeechTextCleaner.cleanForSpeech("What did Solomon[^ch02-1] know about *ennui* and **happiness**?\nLine two.")
        XCTAssertEqual(cleaned, "What did Solomon know about ennui and happiness? Line two.")

        let blocks = [
            SpeakableBlock(id: "b1", en: "Hello *world*[^fn-1].", zh: "你好世界[^fn-1]。"),
            SpeakableBlock(id: "b2", en: "Second paragraph.", zh: "第二段。")
        ]

        let bilingualQueue = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .bilingual)
        XCTAssertEqual(bilingualQueue.count, 4)
        XCTAssertEqual(bilingualQueue[0].language, .en)
        XCTAssertEqual(bilingualQueue[0].text, "Hello world.")
        XCTAssertEqual(bilingualQueue[1].language, .zh)
        XCTAssertEqual(bilingualQueue[1].text, "你好世界。")
        XCTAssertEqual(bilingualQueue[2].blockId, "b2")

        let enOnly = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .en, startingAtBlockIndex: 1)
        XCTAssertEqual(enOnly.count, 1)
        XCTAssertEqual(enOnly[0].blockId, "b2")

        let zhOnly = SpeechTextCleaner.buildQueue(blocks: blocks, mode: .zh)
        XCTAssertEqual(zhOnly.count, 2)
        XCTAssertTrue(zhOnly.allSatisfy { $0.language == .zh })

        let slowRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 0.75)
        let normalRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 1.0)
        let fastRate = SpeechTextCleaner.avSpeechRate(forSpeedMultiplier: 1.5)
        XCTAssertLessThan(slowRate, normalRate)
        XCTAssertLessThan(normalRate, fastRate)
    }

    func testVoiceQualityRankingPrefersPremiumOverEnhancedAndDefault() {
        let candidates = [
            VoiceRankingCandidate(identifier: "en-US-compact", language: "en-US", name: "Samantha", qualityRawValue: AVSpeechSynthesisVoiceQuality.default.rawValue),
            VoiceRankingCandidate(identifier: "en-GB-enhanced", language: "en-GB", name: "Daniel", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
            VoiceRankingCandidate(identifier: "en-AU-premium", language: "en-AU", name: "Matilda", qualityRawValue: AVSpeechSynthesisVoiceQuality.premium.rawValue)
        ]

        let best = SpeechPlaybackManager.pickBestVoiceIdentifier(from: candidates, preferredLocales: ["en-US", "en-GB", "en-AU"])
        XCTAssertEqual(best, "en-AU-premium")

        // When quality ties, preferred locale wins
        let tied = [
            VoiceRankingCandidate(identifier: "en-GB-enh", language: "en-GB", name: "Daniel", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
            VoiceRankingCandidate(identifier: "en-US-enh", language: "en-US", name: "Ava", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue)
        ]
        XCTAssertEqual(
            SpeechPlaybackManager.pickBestVoiceIdentifier(from: tied, preferredLocales: ["en-US", "en-GB"]),
            "en-US-enh"
        )
    }

    func testGitHubAudioDiscoveryAndChapterMatching() throws {
        let treeEntries: [GitHubTreeResponse.Entry] = [
            .init(path: "the-conquest-of-happiness/dist/book.json", type: "blob", sha: "sha-json"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3", type: "blob", sha: "sha-a1"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.en.m4a", type: "blob", sha: "sha-a1-en"),
            .init(path: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.zh.m4a", type: "blob", sha: "sha-a1-zh"),
            .init(path: "the-conquest-of-happiness/dist/audio/manifest.json", type: "blob", sha: "sha-manifest"),
            .init(path: "meditations/audio/book.mp3", type: "blob", sha: "sha-full"),
            .init(path: "meditations/dist/book.json", type: "blob", sha: "sha-med")
        ]

        let books = GitHubLibraryService.extractBooks(from: treeEntries)
        let russell = try XCTUnwrap(books.first(where: { $0.slug == "the-conquest-of-happiness" }))
        XCTAssertEqual(russell.audioTracks.count, 3)
        XCTAssertEqual(russell.audioManifestPath, "the-conquest-of-happiness/dist/audio/manifest.json")

        let enTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .en
        )
        XCTAssertEqual(enTrack?.language, "en")
        XCTAssertEqual(enTrack?.remoteSHA, "sha-a1-en")

        let zhTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .zh
        )
        XCTAssertEqual(zhTrack?.language, "zh")

        let biTrack = LibraryStore.selectBestAudioTrack(
            from: russell.audioTracks,
            chapterId: "01-what-makes-people-unhappy",
            chapterIndex: 1,
            preferredMode: .bilingual
        )
        XCTAssertEqual(biTrack?.language, "bilingual")

        // Whole-book audio fallback
        let med = try XCTUnwrap(books.first(where: { $0.slug == "meditations" }))
        let fullTrack = LibraryStore.selectBestAudioTrack(
            from: med.audioTracks,
            chapterId: "03-book-three",
            chapterIndex: 3,
            preferredMode: .bilingual
        )
        XCTAssertEqual(fullTrack?.remoteRepoPath, "meditations/audio/book.mp3")

        // Raw URL & Auth headers
        let cfg = GitHubRepoConfig(owner: "litchifox", repo: "bilingual-books", branch: "main", token: "ghp_secret")
        let rawURL = GitHubLibraryService.rawFileURL(repoPath: "the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3", config: cfg)
        XCTAssertEqual(rawURL?.absoluteString, "https://raw.githubusercontent.com/litchifox/bilingual-books/main/the-conquest-of-happiness/dist/audio/01-what-makes-people-unhappy.mp3")
        XCTAssertEqual(GitHubLibraryService.authHeaders(config: cfg)["Authorization"], "Bearer ghp_secret")
    }
}
