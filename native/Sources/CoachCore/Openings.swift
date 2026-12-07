import Foundation

public struct OpeningCard: Codable, Equatable, Sendable {
    public let fen: String
    public let answers: [String]
    public let played: String?
}

public struct Repertoire: Codable, Sendable {
    private struct Entry: Codable, Sendable {
        let fen: String
        let white: Bool
        let order: Int
        var answers: [String] = []
        var due = Date.distantPast
        var streak = 0

        func card(played: String? = nil) -> OpeningCard {
            OpeningCard(fen: fen, answers: answers, played: played)
        }
    }

    private var entries: [String: Entry] = [:]

    public init() { self = Self.starter }

    private init(empty: Void) {}

    private static let starter: Self = {
        var lines = Self(empty: ())
        // These short public opening sequences also serve as the first practice cards.
        try! lines.add(pgn: "1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 (3... Nf6 4. d3) 4. c3 Nf6 5. d3 *", white: true)
        try! lines.add(pgn: "1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3 O-O *", white: false)
        return lines
    }()

    public mutating func add(pgn: String, white: Bool) throws {
        let games = try ChessGame.parse(pgn)
        let plies = games.flatMap { $0.moves + $0.variations }.filter { Self.whiteToMove($0.fenBefore) == white }
        guard !plies.isEmpty else { throw ChessInputError("The PGN has no moves for the selected side.") }
        for ply in plies {
            let key = ChessRules.trainingKey(ply.fenBefore)
            var entry = entries[key] ?? Entry(fen: ply.fenBefore, white: white, order: entries.count)
            if !entry.answers.contains(ply.san) { entry.answers.append(ply.san) }
            entries[key] = entry
        }
    }

    public func next(white: Bool, now: Date = Date()) -> OpeningCard? {
        entries.values.filter { $0.white == white && $0.due <= now }
            .min { ($0.due, $0.order) < ($1.due, $1.order) }?.card()
    }

    public func deviation(in game: ChessGame, white: Bool) -> OpeningCard? {
        for ply in game.moves where Self.whiteToMove(ply.fenBefore) == white {
            if let entry = entries[ChessRules.trainingKey(ply.fenBefore)], !entry.answers.contains(ply.san) {
                return entry.card(played: ply.san)
            }
        }
        return nil
    }

    @discardableResult
    public mutating func answer(_ text: String, card: OpeningCard, now: Date = Date()) throws -> Bool {
        let key = ChessRules.trainingKey(card.fen)
        guard var entry = entries[key] else { throw ChessInputError("This position is outside the repertoire.") }
        let move = try ChessRules.play(text, from: card.fen)
        let correct = entry.answers.contains(move.san)
        if correct {
            entry.streak = min(entry.streak + 1, 6)
            entry.due = now.addingTimeInterval(Double(1 << (entry.streak - 1)) * 86_400)
            entries[key] = entry
        } else {
            reveal(card, now: now)
        }
        return correct
    }

    public mutating func reveal(_ card: OpeningCard, now: Date = Date()) {
        let key = ChessRules.trainingKey(card.fen)
        guard var entry = entries[key] else { return }
        entry.streak = 0
        entry.due = now.addingTimeInterval(300)
        entries[key] = entry
    }

    private static func whiteToMove(_ fen: String) -> Bool {
        fen.split(separator: " ").dropFirst().first == "w"
    }
}
