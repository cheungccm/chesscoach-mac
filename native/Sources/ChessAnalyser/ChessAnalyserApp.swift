import AppKit
import CoachCore
import SwiftUI

@main struct ChessAnalyserApp: App {
    @StateObject private var library = Library()
    var body: some Scene {
        Window("Chess Analyser", id: "main") {
            Workspace().environmentObject(library)
                .frame(minWidth: 950, minHeight: 590)
                .tint(pine)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 1210, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open PGN…") { library.importFile() }
                    .keyboardShortcut("o")
                    .disabled(library.busy != nil)
            }
        }
    }
}

enum SectionID: String, CaseIterable, Identifiable {
    case review = "Game review", practice = "Mistake practice", openings = "Opening trainer"
    var id: Self { self }
    var icon: String {
        switch self { case .review: "checkerboard.rectangle"; case .practice: "scope"; case .openings: "books.vertical" }
    }
}

struct Workspace: View {
    @EnvironmentObject var library: Library
    @State private var section = SectionID.review
    @State private var lichess = false
    @State private var ollamaSetup = false
    @State private var ollamaAvailability: LocalOllama.Availability?
    @State private var ollamaCheck = 0
    @State private var explanationError: String?
    private let example = """
    [Event "Example • Scholar's mate"]
    [White "White"]
    [Black "Black"]
    [Result "1-0"]

    1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. Qxf7# 1-0
    """

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Label("Chess Analyser", systemImage: "checkerboard.rectangle")
                    .font(.title2.bold()).padding(.top, 5)
                VStack(spacing: 3) {
                    ForEach(SectionID.allCases) { item in
                        Button { section = item } label: {
                            Label(item.rawValue, systemImage: item.icon)
                                .font(.system(size: 13, weight: section == item ? .semibold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(9)
                                .background(section == item ? Color.accentColor.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
                Divider()
                HStack { Text("Game library").font(.headline); Spacer(); Text("\(library.data.games.count)").foregroundStyle(.secondary) }
                HStack {
                    Button { library.importFile() } label: { Label("PGN", systemImage: "folder") }
                    Button { lichess = true } label: { Label("Lichess", systemImage: "arrow.down.to.line") }
                }.disabled(library.busy != nil)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(library.data.games) { game in
                            Button {
                                library.selectedID = game.id; section = .review
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(game.title).fontWeight(.medium).lineLimit(2)
                                    if !game.details.isEmpty { Text(game.details).font(.caption).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(7)
                                    .background(library.selectedID == game.id ? Color.primary.opacity(0.07) : .clear,
                                                in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Divider()
                Button { openOllama(nil) } label: {
                    Label(ollamaAvailability == .ready ? "Ollama is ready" : "Set up Ollama…",
                          systemImage: ollamaAvailability == .ready ? "checkmark.circle" : "bubble.left.and.text.bubble.right")
                }.buttonStyle(.link)
                if let busy = library.busy {
                    Divider()
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.caption)
                        Spacer()
                        Button { library.cancel() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).accessibilityLabel("Cancel operation")
                    }
                    if library.total > 0 { ProgressView(value: Double(library.completed), total: Double(library.total)) }
                } else if let notice = library.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(16).frame(width: 226).background(.bar)
            Divider()
            Group {
                switch section {
                case .review:
                    if let game = library.selected {
                        ReviewView(record: game, ollamaReady: ollamaAvailability == .ready, setupOllama: openOllama)
                            .id(game.id)
                    }
                    else {
                        ContentUnavailableView {
                            Label("Review a game", systemImage: "checkerboard.rectangle")
                        } description: {
                            Text("Open a PGN or download a finished game from Lichess.")
                        } actions: {
                            HStack {
                                Button("Open PGN…") { library.importFile() }.buttonStyle(.borderedProminent)
                                Button("Try an example") { library.work("Opening game") { try await library.add(example, username: "Black") } }
                            }.disabled(library.busy != nil)
                        }
                    }
                case .practice: PracticeView()
                case .openings: OpeningView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $lichess) { LichessSheet { section = .review; lichess = false } }
        .sheet(isPresented: $ollamaSetup) {
            OllamaSetup(availability: ollamaAvailability, explanationError: explanationError) { ollamaCheck += 1 }
        }
        .task(id: ollamaCheck) {
            ollamaAvailability = nil
            let result = await LocalOllama.shared.availability()
            if !Task.isCancelled { ollamaAvailability = result }
        }
        .onChange(of: library.selectedID) { section = .review }
        .alert("Chess Analyser", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
        .onOpenURL { url in
            if url.isFileURL {
                library.work("Reading PGN") {
                    let content = try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
                    try await library.add(content)
                    section = .review
                }
            }
        }
    }
    private func openOllama(_ error: String?) {
        explanationError = error
        ollamaCheck += 1
        ollamaSetup = true
    }
}

struct LichessSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lichess.username") private var username = ""
    @State private var count = 20
    let finish: () -> Void
    private var name: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Lichess games").font(.title.bold())
            TextField("Public username", text: $username)
            Picker("Recent games", selection: $count) {
                ForEach([5, 10, 20, 50, 100], id: \.self) { Text("\($0)").tag($0) }
            }
            HStack {
                Button("Download to library") {
                    let player = name
                    let limit = count
                    finish()
                    library.work("Downloading games") {
                        let pgn = try await LichessClient().recentPGN(username: player, limit: limit)
                        try await library.add(pgn, username: player)
                    }
                }.buttonStyle(.borderedProminent)
                Button("Export full PGN…") {
                    let player = name
                    guard let url = library.saveLocation("\(player).pgn") else { return }
                    finish()
                    library.work("Exporting Lichess archive") {
                        _ = try await LichessClient().exportAll(username: player, to: url)
                        library.notice = "Saved \(url.lastPathComponent)."
                    }
                }
            }.disabled(name.isEmpty)
            Divider()
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width: 395)
    }
}
