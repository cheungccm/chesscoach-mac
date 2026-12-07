import Darwin
import Foundation

public struct ReviewedMove: Codable, Identifiable, Sendable {
    public var id: Int { ply }
    public let ply: Int
    public let fen, side, san, playedUCI, bestSAN, bestUCI: String
    public let grade, explanation, playedLine, bestLine, theme: String
    public let playedPV, bestPV: [String]
    public let loss: Double
    public var isError: Bool { ["Blunder", "Mistake", "Inaccuracy"].contains(grade) }
}

private struct ReviewError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct Evaluation {
    let chance: Double  // The side to move.
    let centipawns: Int?
    let mate: Int?
    let pv: [String]
}

// All calls for a game run sequentially on one worker task. Keep the move history
// in the UCI position command so Stockfish can recognise repetitions.
private final class Stockfish {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()

    init() throws {
        let paths = [Bundle.main.url(forAuxiliaryExecutable: "stockfish")?.path,
                     "/opt/homebrew/bin/stockfish", "/usr/local/bin/stockfish"].compactMap { $0 }
        let pathEntries = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
        guard let path = (paths + pathEntries.map { "\($0)/stockfish" })
            .first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ReviewError("Stockfish is missing. Install it with brew install stockfish.")
        }
        process.executableURL = URL(fileURLWithPath: path)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try send("uci")
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            while try line(until: deadline) != "uciok" {}
            try send("setoption name Threads value 1")
            try send("isready")
            while try line(until: deadline) != "readyok" {}
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        try? output.fileHandleForReading.close()
    }

    private func send(_ command: String) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }

    private func line(until deadline: TimeInterval) throws -> String {
        while true {
            try Task.checkCancellation()
            if let end = buffer.firstIndex(of: 10) {
                let value = String(decoding: buffer[..<end], as: UTF8.self)
                buffer.removeSubrange(...end)
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                throw ReviewError("Stockfish took too long to respond.")
            }
            let fd = output.fileHandleForReading.fileDescriptor
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw ReviewError("Could not read from Stockfish.") }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(fd, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw ReviewError("Stockfish stopped before it returned an evaluation.") }
            buffer.append(contentsOf: bytes.prefix(count))
        }
    }

    func evaluate(start: String, history: ArraySlice<String>) throws -> Evaluation {
        try send("position fen " + start + (history.isEmpty ? "" : " moves " + history.joined(separator: " ")))
        try send("go depth 16 movetime 360")
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var result: Evaluation?
        while true {
            let words = try line(until: deadline).split(separator: " ")
            if words.first == "bestmove" {
                guard let result else { throw ReviewError("Stockfish returned no score.") }
                return result
            }
            guard words.first == "info", let s = words.firstIndex(of: "score"), s + 2 < words.count,
                  let value = Int(words[s+2]), !words.contains("upperbound"), !words.contains("lowerbound")
            else { continue }
            let pv = words.firstIndex(of: "pv").map { words.dropFirst($0 + 1).map(String.init) } ?? []
            switch words[s+1] {
            case "cp":
                let cp = max(-1000, min(1000, value))
                result = Evaluation(chance: 100 / (1 + exp(-0.00368208 * Double(cp))), centipawns: value, mate: nil, pv: pv)
            case "mate":
                result = Evaluation(chance: value > 0 ? 100 : 0, centipawns: nil, mate: value, pv: pv)
            default: continue
            }
        }
    }
}

private func replay(_ moves: [String], from start: String) throws -> [GamePly] {
    var fen = start
    return try moves.map { move in
        let ply = try ChessRules.play(move, from: fen)
        fen = ply.fenAfter
        return ply
    }
}

private func lineText(_ plies: [GamePly]) -> String {
    plies.enumerated().map { i, ply in
        let fields = ply.fenBefore.split(separator: " ")
        if fields[1] == "w" { return "\(fields[5]). \(ply.san)" }
        if i == 0 { return "\(fields[5])...\(ply.san)" }
        return ply.san
    }.joined(separator: " ")
}

private let pieceNames: [Character:String] = ["p":"pawn","n":"knight","b":"bishop","r":"rook","q":"queen","k":"king"]
private let pieceValues: [Character:Int] = ["p":1,"n":3,"b":3,"r":5,"q":9]

private func pieces(_ fen: String) -> [String:Character] {
    var result: [String:Character] = [:]
    let files = Array("abcdefgh")
    for (rank, row) in fen.prefix(while: { $0 != " " }).split(separator: "/").enumerated() {
        var file = 0
        for char in row {
            if let skip = char.wholeNumberValue { file += skip }
            else {
                result["\(files[file])\(8-rank)"] = char
                file += 1
            }
        }
    }
    return result
}

private func balance(_ fen: String, side: String) -> Int {
    let white = side == "white"
    return pieces(fen).values.reduce(0) { sum, piece in
        sum + (piece.isUppercase == white ? 1 : -1) * (pieceValues[Character(piece.lowercased())] ?? 0)
    }
}

// Verify both targets. A knight can also move out of the way of a discovered check.
func checkingKnightFork(_ ply: GamePly) -> String? {
    guard ply.san.first == "N", ply.san.hasSuffix("+") else { return nil }
    let target = String(ply.uci.dropFirst(2).prefix(2))
    let squares = pieces(ply.fenAfter)
    guard let knight = squares[target] else { return nil }
    let origin = Array(target.utf8)
    let attacked = squares.filter { square, piece in
        guard piece.isUppercase != knight.isUppercase else { return false }
        let coordinates = Array(square.utf8)
        let dx = abs(Int(coordinates[0]) - Int(origin[0]))
        let dy = abs(Int(coordinates[1]) - Int(origin[1]))
        return dx * dy == 2
    }
    guard attacked.values.contains(where: { $0.lowercased() == "k" }),
          let (square, piece) = attacked.sorted(by: { $0.key < $1.key }).first(where: { ["q", "r"].contains($0.value.lowercased()) })
    else { return nil }
    return "The knight on \(target) checks the king and attacks the \(piece.lowercased() == "q" ? "queen" : "rook") on \(square)."
}

public enum LocalReview {
    public static func analyze(startFEN: String, moves: [String], side: String,
                               progress: @escaping @Sendable (Int, Int) -> Void = { _,_ in }) async throws -> [ReviewedMove] {
        let worker = Task.detached(priority: .userInitiated) {
            guard ["white", "black", "both"].contains(side) else { throw ReviewError("Select a side to review.") }
            guard !moves.isEmpty else { return [ReviewedMove]() }
            guard !startFEN.contains(where: { $0.isNewline }), startFEN.split(separator: " ").count == 6 else {
                throw ReviewError("The starting position is invalid.")
            }
            let game = try replay(moves, from: startFEN)
            let history = game.map(\.uci)
            let engine = try Stockfish()
            defer { engine.stop() }
            var before = try engine.evaluate(start: startFEN, history: history.prefix(0))
            var result = [ReviewedMove]()
            for (index, move) in game.enumerated() {
                let after = try engine.evaluate(start: startFEN, history: history.prefix(index+1))
                let color = move.fenBefore.split(separator: " ")[1] == "w" ? "white" : "black"
                if side == "both" || side == color {
                    result.append(try review(index, move, color, before, after))
                }
                before = after
                progress(index+1, moves.count)
            }
            return result
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }

    private static func review(_ index: Int, _ move: GamePly, _ color: String,
                               _ before: Evaluation, _ after: Evaluation) throws -> ReviewedMove {
        let best = try replay(Array(before.pv.prefix(8)), from: move.fenBefore)
        guard let preferred = best.first else { throw ReviewError("Stockfish found no legal continuation.") }
        let replies = try replay(Array(after.pv.prefix(7)), from: move.fenAfter)
        let played = [move] + replies
        let choseBest = move.uci == preferred.uci
        let deliveredMate = move.san.hasSuffix("#")
        let allowsMate = (after.mate ?? 0) > 0 && (before.mate ?? 0) >= 0
        let missesMate = (before.mate ?? 0) > 0 && !deliveredMate && (after.mate ?? 0) >= 0
        let loss = choseBest || deliveredMate ? 0 : max(0, before.chance + after.chance - 100)
        let grade: String
        if choseBest || deliveredMate {
            grade = "Best"
        } else if allowsMate || missesMate {
            // Use the mover's disadvantage before allowing mate, or advantage after missing it.
            let cushion = allowsMate ? -(before.centipawns ?? 0) : -(after.centipawns ?? 0)
            grade = cushion >= 1000 ? "Inaccuracy" : cushion > 700 ? "Mistake" : "Blunder"
        } else {
            grade = loss >= 15 ? "Blunder" : loss >= 10 ? "Mistake" : loss >= 5 ? "Inaccuracy" : "Good"
        }
        var theme = "", text = ""
        if deliveredMate {
            text = "\(move.san) delivers checkmate."
        } else if choseBest {
            text = "\(move.san) is Stockfish’s first choice in this position."
        } else if grade == "Good" {
            text = "\(move.san) keeps the evaluation close to the engine’s choice, \(preferred.san)."
        } else {
            let opponent = color == "white" ? "Black" : "White"
            if allowsMate, let mate = after.mate {
                theme = "Allowed mate"
                text = "\(move.san) lets \(opponent) force checkmate in \(mate)."
            } else if missesMate, let mate = before.mate {
                theme = "Missed mate"
                text = "Before \(move.san), \(preferred.san) started a forced mate in \(mate)."
            } else if let first = replies.first, let fork = checkingKnightFork(first) {
                theme = "Allowed knight fork"
                text = "\(move.san) allows \(first.san). " + fork
            } else if let fork = checkingKnightFork(preferred) {
                theme = "Missed knight fork"
                text = "\(preferred.san) starts a checking fork. " + fork
            } else if let first = replies.first, first.san.contains("x"), first.uci.dropFirst(2).prefix(2) == move.uci.dropFirst(2).prefix(2),
                      let piece = pieces(move.fenAfter)[String(move.uci.dropFirst(2).prefix(2))] {
                theme = "Moved piece captured"
                let name = pieceNames[Character(piece.lowercased())] ?? "piece"
                text = "After \(move.san), \(opponent) can play \(first.san) and take the \(name) you just moved."
            } else {
                let playedEnd = balance(played.last!.fenAfter, side: color)
                let bestEnd = balance(best.last!.fenAfter, side: color)
                if playedEnd < balance(move.fenBefore, side: color), playedEnd < bestEnd {
                    theme = "Material loss"
                    text = "At the end of the lines shown, your material balance is \(bestEnd-playedEnd) points lower after \(move.san) than after \(preferred.san)."
                } else {
                    theme = "Line comparison"
                    text = "Stockfish estimates that \(move.san) costs \(Int(loss.rounded())) points of winning chance."
                }
            }
            if let reply = replies.first { text += " Check \(opponent)’s reply \(reply.san)." }
            text += " Try \(preferred.san) from the original position."
        }
        return ReviewedMove(ply: index, fen: move.fenBefore, side: color, san: move.san,
                            playedUCI: move.uci, bestSAN: preferred.san, bestUCI: preferred.uci,
                            grade: grade, explanation: text, playedLine: lineText(played), bestLine: lineText(best),
                            theme: theme, playedPV: played.map(\.uci), bestPV: best.map(\.uci), loss: loss)
    }

    private static func focus(games: [[ReviewedMove]]) -> (theme: String, count: Int)? {
        var counts = [String:Int]()
        for game in games.suffix(20) {
            let themes = Set(game.filter(\.isError).map(\.theme)).subtracting(["", "Line comparison"])
            for theme in themes { counts[theme, default: 0] += 1 }
        }
        if let (theme, count) = counts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).first,
           count >= 2 {
            return (theme, count)
        }
        return nil
    }

    public static func recommendedTheme(games: [[ReviewedMove]]) -> String? {
        focus(games: games)?.theme
    }

    public static func recommendation(games: [[ReviewedMove]]) -> String {
        let recent = games.suffix(20)
        if let focus = focus(games: games) {
            return "Practise “\(focus.theme)” first. It occurred in \(focus.count) of the last \(recent.count) reviewed games."
        }
        if let move = recent.joined().max(by: { $0.loss < $1.loss }), move.isError {
            return "Replay \(move.san) as \(move.side.capitalized). Look for \(move.bestSAN), then compare the opponent’s replies."
        }
        return "Review more games to identify a repeated mistake."
    }

    /// Let the small model edit a comment by selecting and ordering verified
    /// sentences. Never display chess claims written outside this evidence.
    public static func explain(_ move: ReviewedMove) async throws -> String {
        let tips: [String]
        switch move.theme {
        case "Allowed mate", "Missed mate":
            tips = ["Check the forcing moves first.", "Replay the mating line and identify the squares that cut off the king."]
        case "Allowed knight fork", "Missed knight fork":
            tips = ["Check which squares the knight attacks after giving check.", "Look for a knight check that attacks a second piece."]
        case "Material loss", "Moved piece captured":
            tips = ["Count the material again after the captures finish.", "Before moving, check the opponent’s captures."]
        default:
            tips = ["Replay both lines from the same starting position.", "Pause before the reply and predict the opponent’s best move."]
        }
        let mainFact = move.explanation.components(separatedBy: " Check ").first!
            .components(separatedBy: " Try ").first!
        let played = try replay(move.playedPV, from: move.fen)
        let best = try replay(move.bestPV, from: move.fen)
        var reasons = [mainFact]
        if played.count > 1 {
            let response = played[1]
            let opponent = move.side == "white" ? "Black" : "White"
            if response.san.hasSuffix("#") {
                reasons.append("\(move.san) allows checkmate on the next move with \(response.san).")
            } else if let fork = checkingKnightFork(response) {
                reasons.append("After \(move.san) \(response.san), " + fork.prefix(1).lowercased() + fork.dropFirst())
            } else if move.theme != "Allowed mate" && move.theme != "Missed mate" {
                reasons.append("Stockfish answers \(move.san) with \(response.san) for \(opponent). " + mainFact)
            }
        }
        var alternatives = ["Stockfish’s first choice here is \(move.bestSAN)."]
        if best.count > 1 {
            alternatives.append("Replay the engine’s alternative: " + lineText(Array(best.prefix(4))) + ".")
        }
        let sets = [reasons, alternatives, tips]
        let fields = ["reason", "alternative", "tip"]
        var properties: [String: Any] = [
            "order": ["type":"string", "enum":["reason-first", "alternative-first"]]
        ]
        var prompt = "Compose a brief chess lesson. Choose the clearest verified reason, engine alternative and practice cue. Select their integer indices and choose the order of the first two sentences. The position has already been analysed.\n"
        for (field, choices) in zip(fields, sets) {
            properties[field] = ["type":"integer", "enum": Array(choices.indices)]
            prompt += field + ": " + choices.enumerated().map { "\($0.offset) = \($0.element)" }.joined(separator: " | ") + "\n"
        }
        let url = URL(string: "http://127.0.0.1:11434/api/generate")!
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model":"qwen2.5:0.5b", "stream":false, "prompt":prompt,
            "format":["type":"object","properties":properties,"required":fields + ["order"]],
            "options":["temperature":0,"num_predict":100]
        ])
        let session = URLSession(configuration: .ephemeral, delegate: LoopbackOnly(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        struct Generated: Decodable { let response: String }
        struct Choice: Decodable { let reason, alternative, tip: Int; let order: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let generated = try? JSONDecoder().decode(Generated.self, from: data),
              let choice = try? JSONDecoder().decode(Choice.self, from: Data(generated.response.utf8)),
              reasons.indices.contains(choice.reason), alternatives.indices.contains(choice.alternative),
              tips.indices.contains(choice.tip), ["reason-first", "alternative-first"].contains(choice.order)
        else { throw ReviewError("The local coach could not compose a verified explanation. Check that Ollama has qwen2.5:0.5b.") }
        let fact = reasons[choice.reason], alternative = alternatives[choice.alternative]
        let sentences = choice.order == "reason-first" ? [fact, alternative] : [alternative, fact]
        return (sentences + [tips[choice.tip]]).joined(separator: " ")
    }
}

private final class LoopbackOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
