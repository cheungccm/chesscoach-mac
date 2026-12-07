import Foundation

public struct LocalOllama: Sendable {
    public enum Availability: Sendable { case offline, unavailable, modelMissing, ready }
    public static let model = "qwen2.5:0.5b"
    public static let shared: Self = {
        let session = URLSession(configuration: .ephemeral, delegate: LoopbackOnly(), delegateQueue: nil)
        return Self { try await session.data(for: $0) }
    }()

    let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    static func endpoint(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:11434/api/")!.appendingPathComponent(path)
    }

    public func availability() async -> Availability {
        struct Tags: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        do {
            let request = URLRequest(url: Self.endpoint("tags"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            let (data, response) = try await send(request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return .unavailable }
            return tags.models.contains { $0.name == Self.model } ? .ready : .modelMissing
        } catch { return .offline }
    }

    public func downloadModel() async throws {
        struct PullResult: Decodable { let status: String?; let error: String? }
        var request = URLRequest(url: Self.endpoint("pull"), timeoutInterval: 1800)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": Self.model, "stream": false])
        let (data, response) = try await send(request)
        let result = try? JSONDecoder().decode(PullResult.self, from: data)
        guard (response as? HTTPURLResponse)?.statusCode == 200, result?.status == "success" else {
            throw DownloadError(errorDescription: result?.error ?? "Ollama could not finish the model download.")
        }
    }

    private struct DownloadError: LocalizedError { let errorDescription: String? }
}

private final class LoopbackOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
