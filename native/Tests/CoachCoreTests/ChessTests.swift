import Foundation
import Testing
@testable import CoachCore

struct ChessTests {
    @Test func testMultiGameAnnotationsAndNestedVariations() throws {
        let source = """
        [Event "Matches 🐴"]
        [White "A"]
        [Black "B"]

        1.e4!? {[%clk 0:03:00]} e5 (1... c5 2.Nf3 (2.c3) d6) 2.Bc4 Nc6
        3.Qh5 Nf6 4.Qxf7# 1-0

        [Event "Two"]

        1.d4 d5 *
        """
        let games = try ChessGame.parse(source)
        #expect(games.count == 2)
        let game = games[0]
        #expect(game.moves.count == 7)
        #expect(game.moves.last?.uci == "h5f7")
        #expect(game.moves.last?.san == "Qxf7#")
        #expect(game.variations.map(\.san) == ["c5", "Nf3", "c3", "d6"])
        let exported = game.annotatedPGN(comments: [0: "Try {center}", 6: "Mate."])
        #expect(exported.contains("e4!? {Try (center)} {[%clk"))
        #expect(exported.contains("Qxf7# {Mate.} 1-0"))
        #expect(try ChessGame.parse(exported).first?.moves == game.moves)
    }

    @Test func testSpecialMoves() throws {
        let position = "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"
        #expect(try ChessRules.play("0-0", from: position).fenAfter == "r3k2r/8/8/8/8/8/8/R4RK1 b kq - 1 1")
        #expect(try ChessRules.play("Rxa8+", from: position).fenAfter == "R3k2r/8/8/8/8/8/8/4K2R b Kk - 0 1")
        #expect(try ChessRules.play("a7a8n", from: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1").san == "a8=N")
        #expect(throws: ChessInputError.self) { try ChessRules.play("a7a8", from: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1") }
        let ep = try ChessGame.parse("1.e4 e6 2.e5 d5 3.exd6 e.p. *")[0]
        #expect(ep.moves.last?.fenAfter == "rnbqkbnr/ppp2ppp/3Pp3/8/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3")
        #expect(throws: ChessInputError.self) { try ChessRules.play("exd6", from: "k3r3/8/8/3pP3/8/8/8/4K3 w - d6 0 1") }
        #expect(throws: ChessInputError.self) { try ChessRules.play("O-O", from: "4kr2/8/8/8/8/8/8/4K2R w K - 0 1") }
    }

    @Test func testInvalidInputAndBlackStart() throws {
        #expect(throws: ChessInputError.self) { try ChessGame.parse("1.e4 (1.e3") }
        #expect(throws: ChessInputError.self) { try ChessGame.parse("1.e4 e5 2.Qxe5 *") }
        #expect(throws: ChessInputError.self) { try ChessRules.play("e7e5", from: ChessRules.initialFEN) }
        #expect(throws: ChessInputError.self) { try ChessGame.parse("[FEN \"8/8/8/8/8/8/8/8 w - - 0 1\"]\n*") }
        let fen = "3r2k1/8/8/8/8/8/8/2K5 b - - 10 32"
        let game = try ChessGame.parse("[SetUp \"1\"]\n[FEN \"\(fen)\"]\n\n32... Rd1+ *")[0]
        #expect(game.moves.first?.uci == "d8d1")
        let ambiguous = "4k3/8/8/8/8/8/8/1N2KN2 w - - 0 1"
        #expect(throws: ChessInputError.self) { try ChessRules.play("Nd2", from: ambiguous) }
        #expect(try ChessRules.play("Nfd2", from: ambiguous).uci == "f1d2")
    }

    @Test func testOpeningRecallAndDeviation() throws {
        var rep = Repertoire()
        let now = Date(timeIntervalSince1970: 1_000)
        let card = try #require(rep.next(white: true, now: now))
        #expect(card.answers == ["e4"])
        #expect(rep.next(white: false, now: now) != nil)
        try rep.add(pgn: "1.e4 (1.d4 d5 2.c4) e5 *", white: true)
        let accepted = try rep.answer("d2d4", card: card, now: now)
        #expect(accepted)
        #expect(rep.next(white: true, now: now)?.fen != card.fen)
        let game = try ChessGame.parse("1.Nf3 d5 *")[0]
        #expect(rep.deviation(in: game, white: true)?.played == "Nf3")
        #expect(rep.deviation(in: game, white: true)?.answers == ["e4", "d4"])
        let persisted = try JSONDecoder().decode(Repertoire.self, from: JSONEncoder().encode(rep))
        #expect(persisted.next(white: true, now: now) == rep.next(white: true, now: now))
        #expect(throws: ChessInputError.self) { try rep.add(pgn: "1.c4 e5 2.Qxh8 *", white: true) }
        #expect(rep.deviation(in: game, white: true)?.answers == ["e4", "d4"])
    }

    @Test func testOpeningLessonPlaysThroughForBothSides() throws {
        let rep = Repertoire()
        let white = try #require(rep.lines(white: true).first)
        let black = try #require(rep.lines(white: false).first)
        #expect(white.name == "Italian Game")
        #expect(black.name == "Queen’s Gambit Declined")
        for (line, moves) in [(white, ["e4", "e5", "Nf3", "Nc6", "Bc4", "Nf6", "d3"]),
                              (black, ["d4", "d5", "c4", "e6", "Nc3", "Nf6", "Bg5", "Be7", "e3", "O-O"])] {
            var fen = line.startFEN
            for (index, move) in moves.enumerated() {
                #expect(line.moves(from: fen).contains(move))
                if index.isMultiple(of: 2) == line.white {
                    #expect(line.card(at: fen)?.answers.contains(move) == true)
                    #expect(line.hint(at: fen) != nil)
                } else {
                    #expect(line.card(at: fen) == nil)
                }
                fen = try ChessRules.play(move, from: fen).fenAfter
            }
            #expect(line.moves(from: fen).isEmpty)
        }
    }

    @Test func testImportedBranchesAndLegacyOpeningProgress() throws {
        var rep = Repertoire()
        let now = Date(timeIntervalSince1970: 1_000)
        let pgn = "[Opening \"My line\"]\n\n1. d4 (1. c4 e5 2. Nc3) d5 (1... Nf6 2. c4) 2. c4 *"
        try rep.add(pgn: pgn, white: true)
        let first = try #require(rep.next(white: true, now: now))
        #expect(try rep.answer("d4", card: first, now: now))
        let expectedDue = rep.next(white: true, now: now)
        var data = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(rep)) as? [String: Any])
        data.removeValue(forKey: "savedLines")
        var restored = try JSONDecoder().decode(Repertoire.self, from: JSONSerialization.data(withJSONObject: data))
        #expect(restored.next(white: true, now: now) == expectedDue)
        #expect(restored.next(white: true, now: now)?.fen != first.fen)
        #expect(restored.lines(white: true).first?.card(at: first.fen)?.answers == ["e4"])
        #expect(restored.deviation(in: try ChessGame.parse("1.a3 *")[0], white: true)?.answers == ["e4", "d4", "c4"])
        try restored.add(pgn: pgn, white: true)
        try restored.add(pgn: pgn, white: true)
        #expect(restored.lines(white: true).count == 2)
        #expect(restored.next(white: true, now: now) == expectedDue)
        let persisted = try JSONDecoder().decode(Repertoire.self, from: JSONEncoder().encode(restored))
        let lesson = try #require(persisted.lines(white: true).last)
        #expect(lesson.id == restored.lines(white: true).last?.id)
        #expect(lesson.name == "My line")
        #expect(lesson.card(at: lesson.startFEN)?.answers == ["d4", "c4"])
        let after = try ChessRules.play("d4", from: lesson.startFEN).fenAfter
        #expect(lesson.moves(from: after) == ["d5", "Nf6"])
        let branch = try ChessRules.play("Nf6", from: after).fenAfter
        #expect(lesson.card(at: branch)?.answers == ["c4"])
    }

    @Test func testFilterMixedArchiveWithChess960MarkedFromPosition() throws {
        let chess960 = """
        [Event "2020 Chess9LX"]
        [Variant "From Position"]
        [FEN "rkbqrbnn/pppppppp/8/8/8/8/PPPPPPPP/RKBQRBNN w KQkq - 0 1"]

        1. e4 e5 *
        """
        let orthodox = """
        [Event "From an endgame"]
        [Variant "From Position"]
        [FEN "3r2k1/8/8/8/8/8/8/2K5 b - - 10 32"]

        32... Rd1+ {[%clk 0:03:00]} *
        """
        let other = "[Event \"Variant\"]\n[Variant \"Antichess\"]\n\n1. e4 *"
        let manuallyEntered = "1.d4 (1.e4) d5 *"
        let batch = try ChessGame.reviewablePGN([chess960, orthodox, other, manuallyEntered].joined(separator: "\n\n"))
        #expect(batch.skipped == 2)
        #expect(batch.pgn.contains(orthodox))
        let games = try ChessGame.parse(batch.pgn)
        #expect(games.count == 2)
        #expect(games[0].moves.first?.uci == "d8d1")
        #expect(games[1].variations.first?.san == "e4")
        let unavailable = try ChessGame.reviewablePGN(chess960 + "\n\n" + other)
        #expect(unavailable.skipped == 2)
        #expect(unavailable.pgn.isEmpty)
        #expect(try ChessGame.reviewablePGN(orthodox).pgn == orthodox)
        let invalid = orthodox.replacingOccurrences(of: "3r2k1", with: "8")
        #expect(throws: ChessInputError.self) { try ChessGame.reviewablePGN(invalid) }
        let malformed = try ChessGame.reviewablePGN(chess960 + "\n\n1.e6 *")
        #expect(throws: ChessInputError.self) { try ChessGame.parse(malformed.pgn) }
    }

    @Test func testTrainingUsesLegalEnPassantForTranspositions() {
        let base = "k3r3/8/8/3pP3/8/8/8/4K3 w - "
        #expect(ChessRules.trainingKey(base + "d6 0 1") == ChessRules.trainingKey(base + "- 0 24"))
        let unpinned = "k7/8/8/3pP3/8/8/8/4K3 w - "
        #expect(ChessRules.trainingKey(unpinned + "d6 0 1") != ChessRules.trainingKey(unpinned + "- 0 24"))
    }
}
