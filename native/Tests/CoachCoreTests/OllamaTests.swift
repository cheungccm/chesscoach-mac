import Foundation
import Testing
@testable import CoachCore

struct OllamaTests {
    private func fixture(_ status: Int, _ json: String) -> LocalOllama {
        LocalOllama { request in
            #expect(request.url?.host == "127.0.0.1")
            #expect(request.url?.port == 11434)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }
    }

    @Test func setupDistinguishesConnectionAndExactModel() async {
        let offline = LocalOllama { _ in throw URLError(.cannotConnectToHost) }
        #expect(await offline.availability() == .offline)
        #expect(await fixture(500, "{}").availability() == .unavailable)
        #expect(await fixture(200, "{}").availability() == .unavailable)
        #expect(await fixture(200, #"{"models":[{"name":"qwen2.5:7b"}]}"#).availability() == .modelMissing)
        let ready = LocalOllama { request in
            #expect(request.url?.path == "/api/tags")
            #expect(request.httpMethod == "GET")
            return try await fixture(200, #"{"models":[{"name":"qwen2.5:0.5b"}]}"#).send(request)
        }
        #expect(await ready.availability() == .ready)
    }

    @Test func modelDownloadChecksServerResult() async throws {
        let server = LocalOllama { request in
            #expect(request.url?.path == "/api/pull")
            #expect(request.httpMethod == "POST")
            let body = try #require(request.httpBody)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(json["model"] as? String == LocalOllama.model)
            #expect(json["stream"] as? Bool == false)
            return try await fixture(200, #"{"status":"success"}"#).send(request)
        }
        try await server.downloadModel()
        await #expect(throws: (any Error).self) {
            try await fixture(200, #"{"error":"download interrupted"}"#).downloadModel()
        }
        await #expect(throws: (any Error).self) {
            try await fixture(502, #"{"status":"success"}"#).downloadModel()
        }
    }
}
