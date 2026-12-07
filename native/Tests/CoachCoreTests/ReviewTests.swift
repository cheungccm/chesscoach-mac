import Foundation
import Testing
@testable import CoachCore

struct ReviewTests {
    private let threatened = "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 3 3"

    @Test func testStockfishExplainsMateAndBothLinesReplay() async throws {
        let reviewed = try await LocalReview.analyze(startFEN: threatened, moves: ["g8f6", "h5f7"], side: "both")
        try #require(reviewed.count == 2)
        let miss = reviewed[0]
        #expect(miss.san == "Nf6")
        #expect(miss.grade == "Blunder")
        #expect(miss.theme == "Allowed mate")
        #expect(miss.playedPV.prefix(2) == ["g8f6", "h5f7"])
        #expect(miss.bestUCI == "g7g6")
        #expect(miss.explanation.contains("checkmate in 1"))
        #expect(miss.playedLine.contains("Qxf7#"))
        #expect(miss.bestLine.hasPrefix("3...g6"))
        #expect(reviewed[1].san == "Qxf7#")
        #expect(reviewed[1].grade == "Best")
        #expect(LocalReview.recommendation(games: [[miss, miss], [miss]]).contains("2 of the last 2"))
        #expect(!LocalReview.recommendation(games: [[miss, miss]]).contains("2 of"))
    }

    @Test func testKnightForkNamesBoardTargets() throws {
        let position = "7k/8/8/8/4n3/P7/8/3R3K b - - 0 1"
        let checking = try ChessRules.play("e4f2", from: position)
        #expect(checkingKnightFork(checking) == "The knight on f2 checks the king and attacks the rook on d1.")
        let quiet = try ChessRules.play("e4c3", from: position)
        #expect(checkingKnightFork(quiet) == nil)
        let discovered = try ChessRules.play("a3c4", from: "k7/8/3r4/8/8/N7/8/R6K w - - 0 1")
        #expect(discovered.san.hasSuffix("+"))
        #expect(checkingKnightFork(discovered) == nil)
    }

    @Test func testRejectsInvalidGameBeforeLaunchingEngine() async {
        do {
            _ = try await LocalReview.analyze(startFEN: threatened, moves: ["g8g4"], side: "black")
            Issue.record("Expected an illegal move error.")
        } catch {}
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHESS_TEST_OLLAMA"] == "1"))
    func testLocalOllamaExplainsVerifiedMove() async throws {
        try #require(await LocalOllama.shared.availability() == .ready)
        let moves = try await LocalReview.analyze(startFEN: threatened, moves: ["g8f6"], side: "black")
        let miss = try #require(moves.first)
        let text = try await LocalReview.explain(miss)
        #expect(text.contains("Nf6"))
        #expect(text.contains("g6"))
        #expect(text.contains("checkmate"))
        #expect(text.contains("forcing moves") || text.contains("mating line"))
    }
}
