import Foundation

public struct OpeningCard: Codable, Equatable, Sendable {
    public let fen: String
    public let answers: [String]
    public let played: String?
}

public struct OpeningLine: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let guide: String?
    public let white: Bool
    public let startFEN: String
    private let continuations: [String: [String]]

    fileprivate init(game: ChessGame, white: Bool, name: String, guide: String?, id: String) {
        self.id = id
        self.name = name
        self.guide = guide
        self.white = white
        startFEN = game.moves.first?.fenBefore ?? game.startFEN
        var continuations: [String: [String]] = [:]
        // Full FEN keeps a repeated position at a later move separate from the earlier visit.
        for ply in game.moves + game.variations {
            if !continuations[ply.fenBefore, default: []].contains(ply.san) {
                continuations[ply.fenBefore, default: []].append(ply.san)
            }
        }
        self.continuations = continuations
    }

    public func moves(from fen: String) -> [String] { continuations[fen] ?? [] }

    public func card(at fen: String) -> OpeningCard? {
        guard Repertoire.whiteToMove(fen) == white, let moves = continuations[fen] else { return nil }
        return OpeningCard(fen: fen, answers: moves, played: nil)
    }

    public func hint(at fen: String) -> String? {
        guard let move = card(at: fen)?.answers.first else { return nil }
        switch (id, move) {
        case ("starter-italian", "e4"): return "Your e-pawn takes space in the centre and opens a path for the bishop on f1."
        case ("starter-italian", "Nf3"): return "Your knight develops with an attack on the e5 pawn."
        case ("starter-italian", "Bc4"): return "From c4 your bishop attacks f7, a square defended only by the king."
        case ("starter-italian", "c3"): return "The c-pawn supports a later pawn advance to d4."
        case ("starter-italian", "d3"): return "The d-pawn protects e4 and opens a path for your bishop on c1."
        case ("starter-queens-gambit-declined", "d5"): return "Your d-pawn contests the centre and controls e4."
        case ("starter-queens-gambit-declined", "e6"): return "Support your d5 pawn and open a path for the bishop on f8."
        case ("starter-queens-gambit-declined", "Nf6"): return "Develop your knight to a square where it defends d5."
        case ("starter-queens-gambit-declined", "Be7"): return "Place your bishop between the f6 knight and your queen. This breaks the pin."
        case ("starter-queens-gambit-declined", "O-O"): return "Castle to bring your king away from the centre."
        default: return nil
        }
    }

    fileprivate func matches(_ other: Self) -> Bool {
        white == other.white && name == other.name && startFEN == other.startFEN && continuations == other.continuations
    }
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

    // Version 0.1 stored only the learner's positions. Its imported cards keep their recall dates.
    private var savedLines: [OpeningLine]?

    public init() { self = Self.starter }

    private init(empty: Void) { savedLines = [] }

    private static let starter: Self = {
        var repertoire = Self(empty: ())
        try! repertoire.add(pgn: "1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 (3... Nf6 4. d3) 4. c3 Nf6 5. d3 *",
                            white: true, name: "Italian Game",
                            guide: "Bring your knight to f3 and your bishop to c4. The bishop puts pressure on f7.",
                            id: "starter-italian")
        try! repertoire.add(pgn: "1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 5. e3 O-O *",
                            white: false, name: "Queen’s Gambit Declined",
                            guide: "Meet d4 with d5. Support your centre with e6, then develop your pieces and castle.",
                            id: "starter-queens-gambit-declined")
        return repertoire
    }()

    private var allLines: [OpeningLine] { savedLines ?? Self.starter.savedLines ?? [] }

    public func lines(white: Bool) -> [OpeningLine] { allLines.filter { $0.white == white } }

    public mutating func add(pgn: String, white: Bool, name: String? = nil) throws {
        try add(pgn: pgn, white: white, name: name, guide: nil, id: nil)
    }

    private mutating func add(pgn: String, white: Bool, name: String?, guide: String?, id: String?) throws {
        let games = try ChessGame.parse(pgn)
        var lines = allLines
        var hasPlayerMoves = false
        for game in games {
            let plies = (game.moves + game.variations).filter { Self.whiteToMove($0.fenBefore) == white }
            guard !plies.isEmpty else { continue }
            hasPlayerMoves = true
            let named = [game.tags["Opening"], game.tags["Event"], name]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != "?" }
            let label = named ?? game.moves.prefix(6).map(\.san).joined(separator: " ")
            let line = OpeningLine(game: game, white: white, name: label, guide: guide, id: id ?? UUID().uuidString)
            if !lines.contains(where: { $0.matches(line) }) { lines.append(line) }
            for ply in plies {
                let key = ChessRules.trainingKey(ply.fenBefore)
                var entry = entries[key] ?? Entry(fen: ply.fenBefore, white: white, order: entries.count)
                if !entry.answers.contains(ply.san) { entry.answers.append(ply.san) }
                entries[key] = entry
            }
        }
        guard hasPlayerMoves else { throw ChessInputError("The PGN has no moves for the selected side.") }
        savedLines = lines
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

    fileprivate static func whiteToMove(_ fen: String) -> Bool {
        fen.split(separator: " ").dropFirst().first == "w"
    }
}
