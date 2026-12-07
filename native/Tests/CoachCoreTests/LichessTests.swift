import Foundation
import Testing
@testable import CoachCore

struct LichessTests {
    @Test func testArchiveAndRecentRequests() throws {
        let client = LichessClient()
        let export = try client.request(username: " Example ", limit: nil)
        let url = try #require(export.url)
        #expect(url.path == "/api/games/user/Example")
        #expect(!url.absoluteString.contains("max="))
        #expect(!url.absoluteString.contains("perfType"))
        let recent = try client.request(username: "Example", limit: 5)
        #expect(recent.url!.absoluteString.contains("max=5"))
        #expect(throws: (any Error).self) { try client.request(username: "user/other", limit: 5) }
        #expect(throws: (any Error).self) { try client.request(username: "Example", limit: 0) }
    }

    @Test func testValidationRejectsRateLimitAndTruncatedFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("[Event \"Example\"]\n\n1. e4 e5 *".utf8)
        try data.write(to: file)
        func response(_ status: Int, _ length: Int) -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://lichess.org")!, statusCode: status,
                            httpVersion: "HTTP/1.1", headerFields: ["Content-Length": String(length)])!
        }
        let client = LichessClient()
        #expect(try client.validate(response(200, data.count), file: file) == Int64(data.count))
        #expect(throws: (any Error).self) { try client.validate(response(200, data.count + 1), file: file) }
        #expect(throws: (any Error).self) { try client.validate(response(429, data.count), file: file) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CHESS_TEST_LICHESS"] == "1"))
    func livePublicArchive() async throws {
        let client = LichessClient()
        let player = "STL_Caruana"
        let recent = try await client.recentPGN(username: player, limit: 20)
        let reviewable = try ChessGame.reviewablePGN(recent)
        let sample = try #require(ChessGame.parse(reviewable.pgn).first)
        #expect(!sample.moves.isEmpty)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("Previous archive".utf8).write(to: file)
        let bytes = try await client.exportAll(username: player, to: file)
        let archive = try String(contentsOf: file, encoding: .utf8)
        #expect(bytes == Int64(archive.utf8.count))
        let site = try #require(sample.tags["Site"])
        #expect(archive.contains(site))
        #expect(archive.components(separatedBy: "[Event ").count > 2)
    }
}
