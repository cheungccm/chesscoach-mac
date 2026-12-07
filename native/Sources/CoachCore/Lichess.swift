import Foundation
import Darwin

public struct LichessClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    func request(username: String, limit: Int?) throws -> URLRequest {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: #"^[A-Za-z0-9_-]{1,30}$"#, options: .regularExpression) != nil else {
            throw LichessError("Enter a Lichess username.")
        }
        var url = URLComponents(string: "https://lichess.org/api/games/user/")!
        url.path += name
        var query = ["clocks": "true", "opening": "true", "evals": "false", "ongoing": "false"]
        if let limit {
            guard (1...100).contains(limit) else { throw LichessError("Select 1 to 100 recent games.") }
            query["max"] = String(limit)
            query["perfType"] = "ultraBullet,bullet,blitz,rapid,classical,correspondence"
        }
        url.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
        var req = URLRequest(url: url.url!)
        req.timeoutInterval = 90
        req.setValue("application/x-chess-pgn", forHTTPHeaderField: "Accept")
        return req
    }

    func validate(_ response: URLResponse, file: URL) throws -> Int64 {
        guard let http = response as? HTTPURLResponse else { throw LichessError("Invalid Lichess response.") }
        switch http.statusCode {
        case 200: break
        case 404: throw LichessError("Lichess could not find that player.")
        case 429: throw LichessError("Lichess asked for a pause. Wait at least one minute before trying again.")
        default: throw LichessError("Lichess returned HTTP \(http.statusCode).")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let bytes = try handle.seekToEnd()
        guard bytes > 0 else { throw LichessError("This player has no matching games.") }
        if http.value(forHTTPHeaderField: "Content-Encoding") == nil,
           http.expectedContentLength >= 0, bytes != UInt64(http.expectedContentLength) {
            throw LichessError("The download ended early. Try again.")
        }
        try handle.seek(toOffset: 0)
        let prefix = try handle.read(upToCount: 512) ?? Data()
        guard String(decoding: prefix, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") else {
            throw LichessError("Lichess returned a file without PGN headers.")
        }
        return Int64(bytes)
    }

    public func recentPGN(username: String, limit: Int = 20) async throws -> String {
        let (file, response) = try await session.download(for: request(username: username, limit: limit))
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = try validate(response, file: file)
        guard bytes <= 32 * 1024 * 1024 else { throw LichessError("Request fewer games in this import.") }
        try Task.checkCancellation()
        return try String(contentsOf: file, encoding: .utf8)
    }

    public func exportAll(username: String, to destination: URL) async throws -> Int64 {
        let (file, response) = try await session.download(for: request(username: username, limit: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let size = try validate(response, file: file)
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pgn")
        try Task.checkCancellation()
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: file, to: staging)
        try Task.checkCancellation()
        guard rename(staging.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return size
    }
}

private struct LichessError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
