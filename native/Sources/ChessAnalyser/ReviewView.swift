import CoachCore
import SwiftUI

struct ReviewView: View {
    @EnvironmentObject var library: Library
    let record: SavedGame
    let ollamaReady: Bool
    let setupOllama: (String?) -> Void
    @State private var ply = -1
    @State private var side = "both"
    @State private var flipped = false
    @State private var replay: [GamePly] = []
    @State private var replayIndex = 0
    @State private var replayTitle = ""
    @State private var localNote: String?
    @State private var explanationTask: Task<Void, Never>?
    @State private var explaining = false
    private var game: ChessGame { record.game }
    private var move: GamePly { game.moves[max(0, ply)] }
    private var analysis: ReviewedMove? { record.review.first(where: { $0.ply == ply }) }
    private var fen: String {
        if ply < 0 { return game.startFEN }
        if replay.isEmpty { return move.fenAfter }
        return replayIndex == 0 ? move.fenBefore : replay[replayIndex-1].fenAfter
    }
    private var highlight: String? {
        if ply < 0 { return nil }
        if replay.isEmpty { return move.uci }
        return replayIndex == 0 ? nil : replay[replayIndex-1].uci
    }
    private let moveColumns = [GridItem(.adaptive(minimum: 76), spacing: 4)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title).font(.title.bold()).lineLimit(1)
                    Text([game.tags["Event"], game.tags["Date"], game.tags["Result"]].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button { library.exportReviewed(record) } label: { Label("PGN", systemImage: "square.and.arrow.up") }
                    .help("Export the game and review notes")
            }
            Divider()
            GeometryReader { geometry in
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 12) {
                        ChessBoard(fen: fen, flipped: flipped, last: highlight)
                        if replay.isEmpty {
                            HStack {
                                Button { ply = max(-1,ply-1) } label: { Image(systemName: "chevron.left") }
                                    .disabled(ply < 0).accessibilityLabel("Previous game move")
                                Text(ply < 0 ? "Start" : numbered(move)).font(.system(.body, design: .monospaced))
                                Button { ply = min(game.moves.count-1,ply+1) } label: { Image(systemName: "chevron.right") }
                                    .disabled(ply == game.moves.count-1).accessibilityLabel("Next game move")
                                Spacer()
                                Button { flipped.toggle() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                                    .accessibilityLabel("Flip board")
                            }
                        } else {
                            HStack {
                                Button { replayIndex -= 1 } label: { Image(systemName: "chevron.left") }
                                    .disabled(replayIndex == 0).accessibilityLabel("Previous variation move")
                                Text("\(replayTitle)  \(replayIndex)/\(replay.count)").font(.caption)
                                Button { replayIndex += 1 } label: { Image(systemName: "chevron.right") }
                                    .disabled(replayIndex == replay.count).accessibilityLabel("Next variation move")
                                Spacer()
                                Button("End replay") { replay = [] }
                            }
                        }
                    }
                    .frame(width: min(geometry.size.width * 0.55, max(280, geometry.size.height - 58)))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 13) {
                            Picker("Review side", selection: $side) {
                                Text("Both").tag("both"); Text("White").tag("white"); Text("Black").tag("black")
                            }.pickerStyle(.segmented)
                            Button(record.review.isEmpty ? "Analyse with Stockfish" : "Run a new review") {
                                library.analyse(record, side: side)
                            }.buttonStyle(.borderedProminent).disabled(library.busy != nil)
                            if !record.review.isEmpty {
                                let errors = record.review.filter { ["Blunder", "Mistake", "Inaccuracy"].contains($0.grade) }
                                Menu("Key moments (\(errors.count))") {
                                    ForEach(errors) { entry in
                                        Button("\(numbered(game.moves[entry.ply]))  ·  \(entry.grade)") { ply = entry.ply }
                                    }
                                }.disabled(errors.isEmpty)
                            }
                            Divider()
                            if let analysis {
                                Text("\(numbered(move))   ·   \(analysis.grade)").font(.title3.bold())
                                Text(localNote ?? analysis.explanation).textSelection(.enabled)
                                if !analysis.bestLine.isEmpty {
                                    Text("Stockfish line").font(.headline)
                                    Text(analysis.bestLine).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    ViewThatFits {
                                        HStack { replayButtons(analysis) }
                                        VStack(alignment: .leading) { replayButtons(analysis) }
                                    }
                                }

                                if ollamaReady {
                                    Button(explaining ? "Asking Ollama…" : "Explain with Ollama") { explain(analysis) }
                                        .disabled(explaining || library.busy != nil)
                                } else {
                                    Button("Set up Ollama for explanations…") { setupOllama(nil) }
                                }
                            } else {
                                Text(record.review.isEmpty ? "Select a side and run Stockfish to review the moves." : ply < 0 ? "Select a move to see its review." : "This move is outside the reviewed side.")
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                            Text("Moves").font(.headline)
                            LazyVGrid(columns: moveColumns, alignment: .leading, spacing: 4) {
                                ForEach(game.moves.indices, id: \.self) { i in
                                    Button {
                                        ply = i; replay = []
                                    } label: {
                                        Text(numbered(game.moves[i]))
                                            .font(.system(.caption, design: .monospaced)).padding(.horizontal, 4).padding(.vertical, 5)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(i == ply ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 4))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
                    }
                }
            }
        }
        .padding(22)
        .onAppear { side = record.side; flipped = side == "black" }
        .onChange(of: ply) { clearNote(); replay = [] }
        .onChange(of: record.reviewed) {
            clearNote(); replay = []
            if let first = record.review.first(where: { $0.grade == "Blunder" }) ?? record.review.first(where: { $0.grade == "Mistake" }) { ply = first.ply }
        }
        .onDisappear { clearNote() }
    }

    @ViewBuilder private func replayButtons(_ analysis: ReviewedMove) -> some View {
        Button("Replay best") { play(analysis.bestPV, label: "Best line") }.disabled(analysis.bestPV.isEmpty)
        Button("Replay played") { play(analysis.playedPV, label: "Played line") }.disabled(analysis.playedPV.isEmpty)
    }
    private func play(_ uci: [String], label: String) {
        do {
            var position = move.fenBefore
            let line = try uci.map {
                let step = try ChessRules.play($0, from: position)
                position = step.fenAfter
                return step
            }
            replay = line; replayIndex = 0; replayTitle = label
        } catch { library.error = error.localizedDescription }
    }
    private func explain(_ analysis: ReviewedMove) {
        clearNote()
        explaining = true
        explanationTask = Task { @MainActor in
            do {
                let note = try await LocalReview.explain(analysis)
                guard !Task.isCancelled else { return }
                localNote = note
            } catch {
                guard !Task.isCancelled else { return }
                setupOllama(error.localizedDescription)
            }
            explaining = false
        }
    }
    private func clearNote() {
        explanationTask?.cancel(); explanationTask = nil; localNote = nil; explaining = false
    }
}

func numbered(_ move: GamePly) -> String {
    let fields = move.fenBefore.split(separator: " ")
    guard fields.count >= 6 else { return move.san }
    return "\(fields[5])\(fields[1] == "w" ? "." : "…")\(move.san)"
}
