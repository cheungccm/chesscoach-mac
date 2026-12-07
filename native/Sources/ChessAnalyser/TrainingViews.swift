import CoachCore
import SwiftUI

struct OpeningView: View {
    @EnvironmentObject var library: Library
    @State private var white = true
    @State private var line: OpeningLine?
    @State private var reviewCard: OpeningCard?
    @State private var fen = ChessRules.initialFEN
    @State private var moves: [GamePly] = []
    @State private var guided = true
    @State private var hinted = false
    @State private var missed = false
    @State private var feedback = ""
    @State private var variation = 0

    private var repertoire: Repertoire { library.data.repertoire }
    private var lessons: [OpeningLine] { repertoire.lines(white: white) }
    private var player: String { white ? "White" : "Black" }
    private var opponent: String { white ? "Black" : "White" }
    private var card: OpeningCard? {
        if let reviewCard { return moves.isEmpty ? reviewCard : nil }
        return line?.card(at: fen)
    }
    private var showGuide: Bool { (guided && reviewCard == nil) || hinted }
    private var suggested: GamePly? {
        guard showGuide, let san = card?.answers.first else { return nil }
        return try? ChessRules.play(san, from: fen)
    }
    private func opponentTurn(_ fen: String) -> Bool {
        (fen.split(separator: " ").dropFirst().first == "w") != white
    }
    private var reply: String? {
        guard reviewCard == nil, let line, opponentTurn(fen) else { return nil }
        let choices = line.moves(from: fen)
        guard !choices.isEmpty else { return nil }
        var branch = variation
        for move in moves where opponentTurn(move.fenBefore) {
            branch /= max(1, line.moves(from: move.fenBefore).count)
        }
        return choices[branch % choices.count]
    }
    private var variedReplies: Bool {
        guard let line, reviewCard == nil else { return false }
        return moves.contains { opponentTurn($0.fenBefore) && line.moves(from: $0.fenBefore).count > 1 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Opening trainer").font(.title.bold())
            HStack {
                Picker("Play as", selection: $white) { Text("White").tag(true); Text("Black").tag(false) }
                    .pickerStyle(.segmented).fixedSize()
                if let line {
                    Picker("Opening", selection: Binding(get: { line.id }, set: { id in
                        if let chosen = lessons.first(where: { $0.id == id }) { start(chosen) }
                    })) {
                        ForEach(lessons) { Text($0.name).tag($0.id) }
                    }.frame(maxWidth: 320)
                }
                Spacer()
                Menu("Repertoire") {
                    Button("Import opening PGN…") { importLines() }
                    Button("Review a due position") { nextDue() }
                        .disabled(repertoire.next(white: white) == nil)
                    if let game = library.selected {
                        Button("Train first deviation from selected game") {
                            if let position = repertoire.deviation(in: game.game, white: white) { start(line, card: position) }
                            else { library.notice = "No deviation found at a saved position for this side." }
                        }
                    }
                }.fixedSize()
            }
            Divider()
            GeometryReader { area in
                HStack(alignment: .top, spacing: 22) {
                    MoveInput(fen: fen, flipped: !white, locked: card == nil,
                              last: moves.last?.uci, hint: suggested?.uci) { attempt($0) }
                        .frame(width: min(area.size.width * 0.55, max(240, area.size.height - 45)))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if reviewCard == nil, let line {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(line.name).font(.title2.bold())
                                    if let guide = line.guide { Text(guide).foregroundStyle(.secondary) }
                                }
                                Picker("Training mode", selection: $guided) {
                                    Text("Guided").tag(true); Text("From memory").tag(false)
                                }.pickerStyle(.segmented)
                                    .onChange(of: guided) { hinted = false; feedback = "" }
                            } else if let reviewCard {
                                Text(reviewCard.played == nil ? "Position review" : "Opening deviation").font(.title2.bold())
                                if let played = reviewCard.played { Text("In your game you played " + played + ".") }
                            }
                            turnControls
                            if !feedback.isEmpty { Text(feedback).font(.callout).textSelection(.enabled) }
                            if !moves.isEmpty {
                                Divider()
                                Text("Moves played").font(.headline)
                                Text(moves.map(numbered).joined(separator: "  ")).monospacedDigit().textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
                    }
                }
            }
        }.padding(22)
        .onAppear { start(lessons.first) }
        .onChange(of: white) { start(lessons.first) }
        .task(id: reply.map { fen + " " + $0 }) {
            guard let san = reply else { return }
            do {
                try await Task.sleep(for: .milliseconds(650))
                try Task.checkCancellation()
                let move = try ChessRules.play(san, from: fen)
                advance(move)
                feedback = "\(opponent) played \(move.san)."
            } catch is CancellationError { } catch { library.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var turnControls: some View {
        if let card {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(player) to move").font(.headline)
                if let suggested {
                    Text("Play \(suggested.san)").font(.title2.bold())
                    let from = suggested.uci.prefix(2), to = suggested.uci.dropFirst(2).prefix(2)
                    Text("Move from \(from) to \(to). Drag the piece or click the two squares.")
                    if reviewCard == nil, let explanation = line?.hint(at: fen) { Text(explanation).foregroundStyle(.secondary) }
                    if card.answers.count > 1 { Text("Also in this line: " + card.answers.dropFirst().joined(separator: ", ")).font(.callout) }
                } else {
                    Text("Play your move from memory.")
                    Button("Show move") {
                        do {
                            try library.save { $0.repertoire.reveal(card) }
                            hinted = true
                            missed = true
                        } catch { library.error = error.localizedDescription }
                    }
                }
            }
        } else if reply != nil {
            Text("\(opponent) is moving…").font(.headline)
        } else if reviewCard != nil {
            Text("Position complete").font(.title2.bold())
            if repertoire.next(white: white) != nil { Button("Next due position") { nextDue() }.buttonStyle(.borderedProminent) }
            Button("Back to opening") { start(line ?? lessons.first) }
        } else if let line {
            Text("Line complete").font(.title2.bold())
            Button(guided ? "Try from memory" : "Play again") {
                guided = false
                start(line, variation: variation)
            }.buttonStyle(.borderedProminent)
            if guided { Button("Replay guided line") { start(line, variation: variation) } }
            if variedReplies { Button("Try another reply") { start(line, variation: variation + 1) } }
        }
        if card != nil && reviewCard != nil { Button("Back to opening") { start(line ?? lessons.first) } }
        if card != nil && reviewCard == nil && !moves.isEmpty { Button("Restart line") { start(line, variation: variation) } }
    }

    private func advance(_ move: GamePly) {
        moves.append(move)
        fen = move.fenAfter
        hinted = false
        missed = false
    }

    private func start(_ selection: OpeningLine?, card: OpeningCard? = nil, variation: Int = 0) {
        line = selection
        reviewCard = card
        fen = card?.fen ?? selection?.startFEN ?? ChessRules.initialFEN
        self.variation = variation
        moves = []
        feedback = ""
        hinted = false
        missed = false
    }

    private func nextDue() {
        if let due = repertoire.next(white: white) { start(line, card: due) }
    }

    private func attempt(_ text: String) {
        guard let card else { return }
        do {
            let move = try ChessRules.play(text, from: fen)
            let correct = card.answers.contains(move.san)
            if (!guided || reviewCard != nil) && !missed {
                if correct { try library.save { _ = try $0.repertoire.answer(move.uci, card: card) } }
                else {
                    try library.save { $0.repertoire.reveal(card) }
                    missed = true
                }
            }
            guard correct else {
                feedback = "\(move.san) is legal. Choose a move from this line and try again."
                return
            }
            advance(move)
            feedback = "You played \(move.san)."
        } catch { feedback = error.localizedDescription }
    }

    private func importLines() {
        guard let url = library.choosePGN() else { return }
        let side = white
        library.work("Reading repertoire") {
            let text = try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
            try Task.checkCancellation()
            let before = Set(library.data.repertoire.lines(white: side).map(\.id))
            try library.save { try $0.repertoire.add(pgn: text, white: side, name: url.deletingPathExtension().lastPathComponent) }
            let imported = library.data.repertoire.lines(white: side)
            if side == white, let first = imported.first(where: { !before.contains($0.id) }) { start(first) }
            library.notice = "Saved repertoire moves for " + (side ? "White." : "Black.")
        }
    }
}

private struct Exercise: Identifiable {
    var game: SavedGame
    var move: ReviewedMove
    var id: String { game.id + "#" + String(move.ply) }
}

struct PracticeView: View {
    @EnvironmentObject var library: Library
    @AppStorage("practice.bothSide") private var bothSide = "white"
    @State private var queue: [Exercise] = []
    @State private var index = 0
    @State private var reason = ""
    @State private var verdict = ""
    @State private var ended = false
    @State private var checking = false
    @State private var task: Task<Void, Never>?
    private var current: Exercise? { queue.indices.contains(index) ? queue[index] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mistake practice").font(.title.bold())
            if library.recentReviews.contains(where: { $0.side == "both" }) {
                Picker("For games reviewed on both sides, train", selection: $bothSide) {
                    Text("White").tag("white"); Text("Black").tag("black")
                }.fixedSize()
            }
            if !reason.isEmpty { Text(reason).textSelection(.enabled) }
            Divider()
            if let drill = current {
                GeometryReader { area in
                    HStack(alignment: .top, spacing: 20) {
                        MoveInput(fen: drill.move.fen, flipped: drill.move.side == "black", locked: ended || checking) { attempt($0, drill) }
                            .id(drill.id)
                            .frame(width: min(area.size.width * 0.56, max(280, area.size.height - 45)))
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Position \(index + 1) of \(queue.count)").font(.caption).foregroundStyle(.secondary)
                            Text(drill.game.title).font(.title3.bold())
                            Text("\(drill.move.side.capitalized) to move. Find a better move than \(drill.move.san).")
                            if checking { ProgressView("Checking with Stockfish…") }
                            if !verdict.isEmpty { Text(verdict).font(.headline).textSelection(.enabled) }
                            if ended {
                                Text(drill.move.explanation).textSelection(.enabled)
                                Button("Try again") { ended = false; verdict = "" }
                            } else {
                                Button("Show answer") {
                                    verdict = "Stockfish prefers \(drill.move.bestSAN)."; ended = true
                                }.disabled(checking)
                            }
                            Button(index + 1 == queue.count ? "Restart practice" : "Next position") {
                                if index + 1 == queue.count { reload() }
                                else { index += 1; ended = false; verdict = "" }
                            }.disabled(checking)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ContentUnavailableView("No exercises yet", systemImage: "scope",
                    description: Text("Review a game with Stockfish. Mistakes from your side will appear here."))
            }
        }
        .padding(22)
        .onAppear { reload() }
        .onChange(of: bothSide) { reload() }
        .onDisappear { task?.cancel(); task = nil }
        .onChange(of: library.data.games.compactMap(\.reviewed)) { reload() }
    }

    private func reload() {
        task?.cancel()
        let recent = library.recentReviews
        let games = recent.map { game in
            game.review.filter { game.side != "both" || $0.side == bothSide }
        }
        let errors = zip(recent, games).flatMap { game, moves in
            moves.filter(\.isError).map { Exercise(game: game, move: $0) }
        }
        reason = errors.isEmpty ? "" : LocalReview.recommendation(games: games)
        let solved = library.data.solvedExercises ?? [:]
        let theme = LocalReview.recommendedTheme(games: games)
        let focus = theme.map { tag in errors.filter { $0.move.theme == tag } } ?? errors
        queue = focus.sorted {
            let a = solved[$0.id] ?? .distantPast, b = solved[$1.id] ?? .distantPast
            return a == b ? $0.move.loss > $1.move.loss : a < b
        }
        index = 0; ended = false; checking = false; verdict = ""
    }

    private func attempt(_ text: String, _ drill: Exercise) {
        guard !ended && !checking else { return }
        do {
            let answer = try ChessRules.play(text, from: drill.move.fen)
            if answer.uci == drill.move.bestUCI {
                recordSuccess(drill, text: "Correct. \(answer.san) is the stored engine move.")
            } else if answer.uci == drill.move.playedUCI {
                verdict = "That is the move played in the game. Try another move."
            } else {
                checking = true
                task = Task { @MainActor in
                    do {
                        let moves = try await LocalReview.analyze(startFEN: drill.move.fen, moves: [answer.uci], side: drill.move.side)
                        try Task.checkCancellation()
                        guard let result = moves.first else { throw UIError("Stockfish did not evaluate this move.") }
                        if !result.isError {
                            recordSuccess(drill, text: "\(answer.san) also holds the position.")
                        } else { verdict = "\(answer.san) is a \(result.grade.lowercased()). Try again." }
                    } catch {
                        if !Task.isCancelled { verdict = error.localizedDescription }
                    }
                    if !Task.isCancelled { checking = false }
                }
            }
        } catch { verdict = error.localizedDescription }
    }
    private func recordSuccess(_ drill: Exercise, text: String) {
        do {
            try library.save {
                var progress = $0.solvedExercises ?? [:]
                progress[drill.id] = Date()
                $0.solvedExercises = progress
            }
            ended = true; verdict = text
        } catch { library.error = error.localizedDescription }
    }
}
