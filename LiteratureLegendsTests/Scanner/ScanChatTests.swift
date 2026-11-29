//
//  ScanChatTests.swift
//  LiteratureLegendsTests
//
//  Chatting about scanned documents: prompt building, length cap, and pass-through.
//

import XCTest
@testable import LiteratureLegends

private let matchedPaper = Paper(
    externalApiId: "W1",
    title: "Attention Is All You Need",
    authors: ["A. Vaswani"],
    publicationYear: 2017,
    abstract: "We propose the Transformer.",
    sourceUrl: "https://openalex.org/W1"
)

private let scanOnly = ScanPaperViewModel.scanOnlyPaper(
    for: ScanResult(pageCount: 1, extractedText: "My Notes\nline", detectedDOI: nil)
)

final class GeminiDocumentContextTests: XCTestCase {
    func testWithoutDocumentTextMatchesPaperOnlyContext() {
        let text = GeminiChatService.fullInstruction(paper: matchedPaper, documentText: nil)
        XCTAssertEqual(text, GeminiChatService.systemInstruction + "\n\n" + GeminiChatService.paperContext(matchedPaper))
        XCTAssertFalse(text.contains("Scanned document text"))
    }

    func testBlankDocumentTextIsTreatedAsNone() {
        let text = GeminiChatService.fullInstruction(paper: matchedPaper, documentText: "  \n ")
        XCTAssertFalse(text.contains("Scanned document text"))
    }

    func testMatchedPaperPlusScanLabelsScanAsSecondSource() {
        let text = GeminiChatService.fullInstruction(paper: matchedPaper, documentText: "Methods: we trained...")
        XCTAssertTrue(text.contains("Paper information [1]"))
        XCTAssertTrue(text.contains("Scanned document text [2]:\nMethods: we trained..."))
    }

    func testScanOnlyOmitsPlaceholderMetadataAndLabelsScanAsFirstSource() {
        let text = GeminiChatService.fullInstruction(paper: scanOnly, documentText: "Hello world")
        XCTAssertFalse(text.contains("Paper information"))
        XCTAssertFalse(text.contains("Abstract: Not available."))
        XCTAssertTrue(text.contains("Scanned document text [1]:\nHello world"))
    }

    func testLongDocumentTextIsCappedAndNoted() {
        let long = String(repeating: "a", count: GeminiChatService.maxDocumentCharacters + 500)
        let text = GeminiChatService.fullInstruction(paper: scanOnly, documentText: long)
        XCTAssertTrue(text.contains("Text cut off after"))
        XCTAssertFalse(text.contains(long))
    }

    func testRequestBodyCarriesDocumentText() throws {
        let body = GeminiChatService.makeBody(question: "What are the methods?", paper: scanOnly,
                                              documentText: "Methods: xyz", history: [])
        XCTAssertTrue(body.systemInstruction.parts.first?.text.contains("Methods: xyz") == true)
        XCTAssertEqual(body.contents.last?.parts.first?.text, "What are the methods?")
    }
}

private final class RecordingChatService: ChatService, @unchecked Sendable {
    var isConfigured: Bool { true }
    private(set) var receivedDocumentText: String??

    func answer(question: String, about paper: Paper, history: [ChatMessage]) async throws -> ChatReply {
        ChatReply(text: "plain", isTruncated: false)
    }

    func answer(question: String, about paper: Paper, documentText: String?, history: [ChatMessage]) async throws -> ChatReply {
        receivedDocumentText = .some(documentText)
        return ChatReply(text: "with scan", isTruncated: false)
    }
}

@MainActor
final class ScanChatViewModelTests: XCTestCase {
    func testViewModelSendsDocumentTextToService() async {
        let service = RecordingChatService()
        let viewModel = PaperChatViewModel(
            paper: scanOnly,
            service: service,
            limiter: DailyQuestionLimiter(defaults: UserDefaults(suiteName: "ScanChatTests-\(UUID())")!),
            documentText: "scanned body"
        )
        viewModel.draft = "What is this about?"
        await viewModel.send()

        XCTAssertEqual(service.receivedDocumentText, .some("scanned body"))
        XCTAssertEqual(viewModel.messages.last?.text, "with scan")
    }

    func testSourceLabels() {
        let service = MockChatService(delay: .zero)
        XCTAssertEqual(PaperChatViewModel(paper: scanOnly, service: service, documentText: "x").sourceLabel,
                       "[1] Scanned document")
        XCTAssertTrue(PaperChatViewModel(paper: matchedPaper, service: service, documentText: "x")
            .sourceLabel.hasSuffix("[2] Scanned pages"))
        XCTAssertEqual(PaperChatViewModel(paper: matchedPaper, service: service).sourceLabel,
                       "[1] Attention Is All You Need (2017)")
    }

    func testScanOnlyPaperUsesTitleLineAndDOI() {
        let scan = ScanResult(pageCount: 1, extractedText: "Great Title\nbody", detectedDOI: "10.1/abc")
        let paper = ScanPaperViewModel.scanOnlyPaper(for: scan)
        XCTAssertTrue(paper.isScanOnly)
        XCTAssertEqual(paper.title, "Great Title")
        XCTAssertEqual(paper.doi, "10.1/abc")
    }
}
