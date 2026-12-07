import AppKit
import CoachCore
import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct SavedGame: Codable, Identifiable {
    let id: String
    let game: ChessGame
    var side: String
    var review: [ReviewedMove] = []
    var reviewed: Date?
    var title: String { "\(game.tags["White"] ?? "White") – \(game.tags["Black"] ?? "Black")" }
    var details: String {
        [game.tags["Date"], game.tags["Result"]].compactMap { $0 }.joined(separator: "  ·  ")
    }

    init(game: ChessGame, username: String?) {
        self.game = game
        let tags = game.tags
        let site = tags["Site"] ?? ""
        let link = tags["Link"] ?? site
        if let url = URL(string: link), let host = url.host?.lowercased(),
           ["www.chess.com", "chess.com", "lichess.org"].contains(host), url.path.count > 1 {
            self.id = host + url.path
        } else {
            let headers = ["White", "Black", "Date", "UTCTime", "Event", "Round"].map { tags[$0] ?? "" }
            let identity = (headers + [game.startFEN, game.moves.map(\.uci).joined(separator: " ")]).joined(separator: "\n")
            self.id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let black = tags["Black"] ?? ""
        let white = tags["White"] ?? ""
        if let username, black.caseInsensitiveCompare(username) == .orderedSame { side = "black" }
        else if let username, white.caseInsensitiveCompare(username) == .orderedSame { side = "white" }
        else { side = "both" }
    }
}

struct LibraryData: Codable {
    var games: [SavedGame] = []
    var repertoire = Repertoire()
    var solvedExercises: [String: Date]?
}

@MainActor final class Library: ObservableObject {
    @Published private(set) var data = LibraryData()
    @Published var selectedID: String?
    @Published var error: String?
    @Published var busy: String?
    @Published var notice: String?
    @Published var completed = 0
    @Published var total = 0
    private var task: Task<Void, Never>?
    private var jobID: UUID?
    private var readOnly = false
    private let file = URL.applicationSupportDirectory.appending(path: "Chess Analyser Swift/library.json")
    var selected: SavedGame? { data.games.first { $0.id == selectedID } }
    var recentReviews: [SavedGame] {
        Array(data.games.filter { $0.reviewed != nil }
            .sorted { ($0.reviewed ?? .distantPast) > ($1.reviewed ?? .distantPast) }.prefix(20))
    }

    init() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            data = try JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: file))
            guard data.games.allSatisfy({ saved in
                !saved.game.moves.isEmpty && saved.review.allSatisfy { saved.game.moves.indices.contains($0.ply) }
            }) else { throw CocoaError(.fileReadCorruptFile) }
            selectedID = data.games.first?.id
        } catch {
            readOnly = true
            self.error = "Could not read the library at \(file.path). Your saved file is intact. \(error.localizedDescription)"
        }
    }

    func save(_ update: (inout LibraryData) throws -> Void) throws {
        guard !readOnly else { throw CocoaError(.fileReadCorruptFile) }
        var next = data
        try update(&next)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        data = next
    }

    func work(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil else { return }
        let id = UUID()
        jobID = id
        busy = label
        notice = nil
        completed = 0
        total = 0
        task = Task {
            do { try await operation() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            if jobID == id { task = nil; busy = nil; jobID = nil }
        }
    }

    func cancel() { task?.cancel() }

    func add(_ text: String, username: String? = nil) async throws {
        let (games, skipped) = try await Task.detached(priority: .userInitiated) {
            let batch = try ChessGame.reviewablePGN(text)
            if batch.pgn.isEmpty && batch.skipped > 0 {
                throw UIError("These \(batch.skipped) games use other chess rules. Choose a larger batch or open a standard chess PGN.")
            }
            return (try ChessGame.parse(batch.pgn), batch.skipped)
        }.value
        try Task.checkCancellation()
        let records = games.filter { !$0.moves.isEmpty }.map { SavedGame(game: $0, username: username) }
        guard let first = records.first else { throw UIError("The PGN contains no games with moves.") }
        var known = Set(data.games.map(\.id))
        let new = records.filter { known.insert($0.id).inserted }
        if !new.isEmpty { try save { $0.games.insert(contentsOf: new, at: 0) } }
        selectedID = new.first?.id ?? first.id
        notice = "Added \(new.count) of \(records.count) games." + (skipped > 0 ? " Skipped \(skipped) variant games." : "")
    }

    func choosePGN() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText, .plainText]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func importFile() {
        guard let url = choosePGN() else { return }
        work("Reading PGN") {
            let content = try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
            try await self.add(content)
        }
    }

    func saveLocation(_ filename: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func analyse(_ record: SavedGame, side: String) {
        work("Stockfish review") {
            let job = self.jobID
            let moves = try await LocalReview.analyze(startFEN: record.game.startFEN, moves: record.game.moves.map(\.uci), side: side) { done, count in
                Task { @MainActor in
                    guard self.jobID == job, self.busy != nil else { return }
                    self.completed = done; self.total = count
                }
            }
            try Task.checkCancellation()
            try self.save {
                guard let i = $0.games.firstIndex(where: { $0.id == record.id }) else { return }
                $0.games[i].review = moves; $0.games[i].side = side; $0.games[i].reviewed = Date()
            }
            self.notice = "Review saved."
        }
    }

    func exportReviewed(_ record: SavedGame) {
        guard let url = saveLocation("Reviewed game.pgn") else { return }
        do {
            let comments = Dictionary(uniqueKeysWithValues: record.review.map { move in
                (move.ply, "\(move.grade). \(move.explanation) Stockfish: \(move.bestLine)")
            })
            try record.game.annotatedPGN(comments: comments).write(to: url, atomically: true, encoding: .utf8)
            notice = "Saved \(url.lastPathComponent)."
        } catch { self.error = error.localizedDescription }
    }
}

struct UIError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
