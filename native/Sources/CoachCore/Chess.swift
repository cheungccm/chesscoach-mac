import ChessKit
import Foundation

public struct GamePly: Codable, Equatable, Sendable {
    public let fenBefore: String
    public let fenAfter: String
    public let san: String
    public let uci: String
}

struct ChessInputError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

public enum ChessRules {
    public static let initialFEN = Position.standard.fen
    private static let sanPattern = try! NSRegularExpression(
        pattern: #"^([KQRBN]?)([a-h]?)([1-8]?)(x?)([a-h][1-8])(?:=([QRBN]))?$"#
    )

    static func position(_ fen: String) throws -> Position {
        let fields = fen.split(separator: " ")
        let invalid = ChessInputError("Invalid starting position in FEN.")
        guard fields.count == 6, ["w", "b"].contains(fields[1]),
              fields[2] == "-" || (fields[2].allSatisfy("KQkq".contains) && Set(fields[2]).count == fields[2].count),
              let halfmove = Int(fields[4]), (0...100_000_000).contains(halfmove),
              let fullmove = Int(fields[5]), (1...100_000_000).contains(fullmove) else { throw invalid }
        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8, fields[0].filter({ $0 == "K" }).count == 1,
              fields[0].filter({ $0 == "k" }).count == 1 else { throw invalid }
        for (index, rank) in ranks.enumerated() {
            var squares = 0
            for c in rank {
                if "12345678".contains(c) { squares += c.wholeNumberValue! }
                else if "KQRBNPkqrbnp".contains(c) {
                    guard !(index == 0 || index == 7) || !"Pp".contains(c) else { throw invalid }
                    squares += 1
                } else { throw invalid }
            }
            guard squares == 8 else { throw invalid }
        }
        let ep = fields[3]
        guard ep == "-" || (ep.count == 2 && "abcdefgh".contains(ep.first!) &&
                            ep.last == (fields[1] == "w" ? "6" : "3")),
              let position = Position(fen: fields.joined(separator: " ")) else { throw invalid }
        if ep != "-" {
            let target = Square(String(ep))
            let pawn = position.piece(at: fields[1] == "w" ? target.down : target.up)
            guard position.piece(at: target) == nil, pawn?.kind == .pawn,
                  pawn?.color == position.sideToMove.opposite else { throw invalid }
        }
        for right in fields[2] where right != "-" {
            let color: Piece.Color = right.isUppercase ? .white : .black
            let rank = right.isUppercase ? "1" : "8"
            let rookFile = right.lowercased() == "k" ? "h" : "a"
            guard let king = position.piece(at: Square("e" + rank)), king.kind == .king, king.color == color,
                  let rook = position.piece(at: Square(rookFile + rank)), rook.kind == .rook, rook.color == color
            else { throw invalid }
        }
        for color in Piece.Color.allCases {
            let pieces = position.pieces.filter { $0.color == color }
            guard pieces.count <= 16, pieces.filter({ $0.kind == .pawn }).count <= 8 else { throw invalid }
        }
        guard !Board(position: position).isInCheck(position.sideToMove.opposite) else { throw invalid }
        return position
    }

    public static func play(_ sanOrUCI: String, from fen: String) throws -> GamePly {
        let position = try position(fen)
        var board = Board(position: position)
        let token = sanOrUCI.trimmingCharacters(in: .whitespacesAndNewlines)
        let illegal = ChessInputError("Illegal or ambiguous move “\(token)” in \(fen).")
        let bare = String(token.reversed().drop(while: { "!?+#".contains($0) }).reversed())
            .replacingOccurrences(of: "0", with: "O")
        let start: Square
        let end: Square
        let promotion: Piece.Kind?
        let isUCI = token.range(of: #"^[a-h][1-8][a-h][1-8][qrbn]?$"#, options: .regularExpression) != nil
        if isUCI {
            start = Square(String(token.prefix(2)))
            end = Square(String(token.dropFirst(2).prefix(2)))
            promotion = token.count == 5 ? Piece.Kind(rawValue: String(token.suffix(1)).uppercased()) : nil
        } else if bare == "O-O" || bare == "O-O-O" {
            let rank = position.sideToMove == .white ? "1" : "8"
            start = Square("e" + rank)
            end = Square((bare == "O-O" ? "g" : "c") + rank)
            promotion = nil
        } else {
            let text = bare as NSString
            guard let match = sanPattern.firstMatch(in: bare, range: NSRange(location: 0, length: text.length))
            else { throw illegal }
            func field(_ n: Int) -> String {
                let range = match.range(at: n)
                return range.location == NSNotFound ? "" : text.substring(with: range)
            }
            let kind = Piece.Kind(rawValue: field(1)) ?? .pawn
            let file = field(2)
            let rank = field(3)
            end = Square(field(5))
            promotion = field(6).isEmpty ? nil : Piece.Kind(rawValue: field(6))
            let candidates = position.pieces.filter { piece in
                piece.color == position.sideToMove && piece.kind == kind &&
                    (file.isEmpty || file == piece.square.file.rawValue) &&
                    (rank.isEmpty || rank == String(piece.square.rank.value)) &&
                    board.canMove(pieceAt: piece.square, to: end)
            }
            guard candidates.count == 1, let piece = candidates.first else { throw illegal }
            start = piece.square
        }
        guard let piece = position.piece(at: start), piece.color == position.sideToMove,
              position.piece(at: end)?.kind != .king,
              (piece.kind == .pawn && (end.rank.value == 1 || end.rank.value == 8)) == (promotion != nil),
              var move = board.move(pieceAt: start, to: end) else { throw illegal }
        if let promotion { move = board.completePromotion(of: move, to: promotion) }
        let san = move.san
        let canonical = String(san.prefix(while: { $0 != "+" && $0 != "#" }))
        guard isUCI || bare == canonical else { throw illegal }
        return GamePly(fenBefore: fen, fenAfter: board.position.fen, san: san, uci: move.lan)
    }

    /// The first four FEN fields identify a position. An unusable en passant square
    /// does not change the available moves or the identity of a training card.
    static func trainingKey(_ fen: String) -> String {
        var fields = fen.split(separator: " ").prefix(4).map(String.init)
        if fields.count == 4, fields[3] != "-", let position = Position(fen: fen) {
            let board = Board(position: position)
            let target = Square(fields[3])
            let canCapture = position.pieces.contains {
                $0.kind == .pawn && $0.color == position.sideToMove &&
                    $0.square.file != target.file && board.canMove(pieceAt: $0.square, to: target)
            }
            if !canCapture { fields[3] = "-" }
        }
        return fields.joined(separator: " ")
    }
}

public struct ChessGame: Codable, Sendable {
    public let tags: [String: String]
    public let startFEN: String
    public let moves: [GamePly]
    public let sourcePGN: String
    fileprivate let offsets: [Int]
    let variations: [GamePly]

    public static func parse(_ pgn: String) throws -> [ChessGame] {
        try PGNReader().read(pgn)
    }

    /// Keeps standard-chess games for review. Raw archive export uses the original text.
    public static func reviewablePGN(_ input: String) throws -> (pgn: String, skipped: Int) {
        try PGNReader().reviewable(input)
    }

    public func annotatedPGN(comments: [Int: String]) -> String {
        let text = NSMutableString(string: sourcePGN)
        for i in comments.keys.sorted(by: >) {
            guard offsets.indices.contains(i), let comment = comments[i], !comment.isEmpty,
                  (0...text.length).contains(offsets[i]) else { continue }
            let safe = comment.replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")")
            text.insert(" {\(safe)}", at: offsets[i])
        }
        return text as String
    }
}

private struct PGNReader {
    // The last branch catches malformed delimiters instead of silently skipping them.
    private static let lex = try! NSRegularExpression(pattern:
        #"(?m)\s+|\[\s*([A-Za-z0-9_]+)\s+"((?:\\.|[^"\\])*)"\s*\]|\{[^}]*\}|;[^\r\n]*|^%[^\r\n]*|\(|\)|\$\d+|\d+\.(?:\.\.)?|[^\s\[\]{}();$]+|."#)
    private static let results: Set<String> = ["*", "1-0", "0-1", "1/2-1/2"]

    func reviewable(_ input: String) throws -> (pgn: String, skipped: Int) {
        // Most manual PGNs contain no variant tag and can pass directly to the strict reader.
        guard input.contains("Variant") else { return (input, 0) }
        let source = input as NSString
        var pieces: [String] = []
        var skipped = 0
        var start = 0
        var variant: String?
        var fen: String?
        var hasMovetext = false
        var finished = false
        var depth = 0

        func appendBlock(through end: Int) throws {
            if try Self.supports(variant: variant, fen: fen) {
                pieces.append(source.substring(with: NSRange(location: start, length: end - start)))
            } else {
                skipped += 1
            }
            start = end
            variant = nil
            fen = nil
            hasMovetext = false
            finished = false
            depth = 0
        }

        for match in Self.lex.matches(in: input, range: NSRange(location: 0, length: source.length)) {
            let range = match.range
            let token = source.substring(with: range)
            guard let first = token.first, !first.isWhitespace, first != "\u{feff}" else { continue }
            if (first == "{" && token.last == "}") || first == ";" || first == "%" { continue }
            let isTag = match.range(at: 1).location != NSNotFound
            if finished || (isTag && hasMovetext) { try appendBlock(through: range.location) }
            if isTag {
                let key = source.substring(with: match.range(at: 1))
                if key == "Variant" { variant = source.substring(with: match.range(at: 2)) }
                if key == "FEN" { fen = source.substring(with: match.range(at: 2)) }
            } else {
                hasMovetext = true
                if token == "(" { depth += 1 }
                if token == ")" { depth -= 1 }
                finished = depth == 0 && Self.results.contains(token)
            }
        }
        try appendBlock(through: source.length)
        return skipped == 0 ? (input, 0) : (pieces.joined(separator: "\n\n"), skipped)
    }

    private static func supports(variant: String?, fen: String?) throws -> Bool {
        switch variant?.lowercased() {
        case nil, "standard", "chess": return true
        case "from position":
            guard let fen else { return true }
            do { _ = try ChessRules.position(fen); return true }
            catch {
                // Some Lichess events use "From Position" for Chess960 games.
                // Check that only the castling setup makes the FEN non-orthodox.
                var fields = fen.split(separator: " ").map(String.init)
                guard fields.count == 6, !fields[2].isEmpty,
                      fields[2].allSatisfy("KQkqABCDEFGHabcdefgh".contains),
                      Set(fields[2]).count == fields[2].count else { throw error }
                fields[2] = "-"
                _ = try ChessRules.position(fields.joined(separator: " "))
                return false
            }
        default: return false
        }
    }

    func read(_ input: String) throws -> [ChessGame] {
        let source = input.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}")) as NSString
        var games: [ChessGame] = []
        var tags: [String: String] = [:]
        var moves: [GamePly] = []
        var variations: [GamePly] = []
        var offsets: [Int] = []
        var frames: [(fen: String, previous: String?)] = []
        var fen = ChessRules.initialFEN
        var previous: String?
        var gameStart: Int?
        var gameEnd = 0
        var finished = false

        func finish() throws {
            guard let first = gameStart else { return }
            guard frames.isEmpty else { throw ChessInputError("Unclosed PGN variation.") }
            guard !moves.isEmpty || !tags.isEmpty || finished else { throw ChessInputError("No game found.") }
            let startFEN = tags["FEN"] ?? ChessRules.initialFEN
            _ = try ChessRules.position(startFEN)
            games.append(ChessGame(tags: tags, startFEN: startFEN, moves: moves,
                                   sourcePGN: source.substring(with: NSRange(location: first, length: gameEnd - first)),
                                   offsets: offsets, variations: variations))
            tags = [:]
            moves = []
            variations = []
            offsets = []
            previous = nil
            gameStart = nil
            finished = false
            fen = ChessRules.initialFEN
        }

        for match in Self.lex.matches(in: source as String, range: NSRange(location: 0, length: source.length)) {
            let range = match.range
            let token = source.substring(with: range)
            guard let first = token.first, !first.isWhitespace else { continue }
            let isTag = match.range(at: 1).location != NSNotFound
            let comment = first == "{" && token.last == "}" || first == ";" || first == "%"
            if (isTag && !moves.isEmpty) || (finished && !comment) { try finish() }
            gameStart = gameStart ?? range.location
            gameEnd = NSMaxRange(range)
            if comment { continue }
            if isTag {
                let key = source.substring(with: match.range(at: 1))
                let value = source.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: #"\\(["\\])"#, with: "$1", options: .regularExpression)
                if key == "Variant", !["standard", "chess", "from position"].contains(value.lowercased()) {
                    throw ChessInputError("This PGN uses the unsupported variant “\(value)”.")
                }
                tags[key] = value
                if key == "FEN" { fen = try ChessRules.position(value).fen }
            } else if token == "(" {
                guard let before = previous else { throw ChessInputError("Variation has no preceding move.") }
                frames.append((fen, previous))
                fen = before
                previous = nil
            } else if token == ")" {
                guard let parent = frames.popLast() else { throw ChessInputError("Unexpected closing parenthesis in PGN.") }
                fen = parent.fen
                previous = parent.previous
            } else if Self.results.contains(token) {
                if frames.isEmpty { finished = true }
            } else if first == "$" && token.count > 1 || token == "..." ||
                        (first.isNumber && token.last == ".") || token == "e.p." || token.allSatisfy("!?".contains) {
                continue
            } else {
                let ply = try ChessRules.play(token, from: fen)
                if frames.isEmpty {
                    moves.append(ply)
                    offsets.append(gameEnd - gameStart!)
                } else { variations.append(ply) }
                previous = fen
                fen = ply.fenAfter
            }
        }
        try finish()
        guard !games.isEmpty else { throw ChessInputError("No game found in PGN.") }
        return games
    }
}
