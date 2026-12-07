import CoachCore
import SwiftUI

struct OpeningView: View {
    @EnvironmentObject var library: Library
    @State private var white = true
    @State private var card: OpeningCard?
    @State private var feedback = ""
    @State private var finished = false
    @State private var gameCard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Opening trainer").font(.title.bold())
            HStack {
                Picker("Play as", selection: $white) { Text("White").tag(true); Text("Black").tag(false) }
                    .pickerStyle(.segmented).frame(width: 190)
                Button("Add repertoire PGN…") { importLines() }
            }
            Divider()
            GeometryReader { area in
                HStack(alignment: .top, spacing: 22) {
                    if let card {
                        MoveInput(fen: card.fen, flipped: !white, locked: finished) { attempt($0, on: card) }
                            .frame(width: min(area.size.width * 0.56, max(280, area.size.height - 44)))
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        if let card {
                            Text(white ? "White to move" : "Black to move").font(.title3.bold())
                            if gameCard, let played = card.played {
                                Text("In the selected game you played \(played).")
                            }
                            Text("Play a saved repertoire move. Select the piece and its destination, or enter the move below the board.")
                                .foregroundStyle(.secondary)
                            if !feedback.isEmpty { Text(feedback).font(.headline).textSelection(.enabled) }
                            if finished {
                                Button("Next position") { next() }.buttonStyle(.borderedProminent)
                            } else {
                                Button("Show answer") {
                                    do {
                                        try library.save { $0.repertoire.reveal(card) }
                                        feedback = "Saved moves: " + card.answers.joined(separator: ", ")
                                        finished = true
                                    } catch { library.error = error.localizedDescription }
                                }
                            }
                        } else {
                            Text("No positions due").font(.title3.bold())
                            Button("Check again") { next() }
                        }
                        Divider()
                        if let game = library.selected {
                            Text("From your library").font(.headline)
                            Text(game.title).font(.callout)
                            Button("Train first deviation") {
                                if let position = library.data.repertoire.deviation(in: game.game, white: white) {
                                    card = position; gameCard = true; finished = false; feedback = ""
                                } else { library.notice = "No deviation found at a saved position for this side." }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(22)
            .onAppear { next() }.onChange(of: white) { next() }
    }
    func next() {
        card = library.data.repertoire.next(white: white)
        feedback = ""; finished = false; gameCard = false
    }
    func importLines() {
        guard let url = library.choosePGN() else { return }
        let side = white
        library.work("Reading repertoire") {
            let text = try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
            try Task.checkCancellation()
            try library.save { try $0.repertoire.add(pgn: text, white: side) }
            library.notice = "Saved repertoire moves for " + (side ? "White." : "Black.")
            next()
        }
    }
    func attempt(_ move: String, on card: OpeningCard) {
        do {
            var correct = false
            try library.save { correct = try $0.repertoire.answer(move, card: card) }
            feedback = correct ? "Correct. \(card.answers.joined(separator: ", "))" : "Outside this repertoire. Saved moves: " + card.answers.joined(separator: ", ")
            finished = true
        } catch { feedback = error.localizedDescription }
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
