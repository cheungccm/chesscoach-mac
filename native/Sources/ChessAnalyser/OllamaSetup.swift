import AppKit
import CoachCore
import SwiftUI

struct OllamaSetup: View {
    let availability: LocalOllama.Availability?
    let explanationError: String?
    let check: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var downloading = false
    @State private var actionError: String?
    private let command = "ollama pull " + LocalOllama.model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Local explanations with Ollama").font(.title2.bold())
            Text("Stockfish finds the moves. Qwen uses Stockfish’s findings to explain a move on your Mac.")
                .foregroundStyle(.secondary)
            Divider()
            if let explanationError {
                Text("The last explanation failed. " + explanationError).textSelection(.enabled)
            }
            switch availability {
            case nil:
                ProgressView("Checking Ollama on this Mac…")
            case .offline, .unavailable:
                Label(availability == .offline ? "Open Ollama on this Mac" : "Check the Ollama connection",
                      systemImage: "desktopcomputer").font(.headline)
                if availability == .unavailable {
                    Text("The service on port 11434 did not return an Ollama model list. Restart Ollama and check again.")
                } else {
                    if let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") {
                        Text("Ollama is installed. Start it to connect the local coach.")
                        Button("Open Ollama") {
                            Task {
                                actionError = nil
                                do {
                                    _ = try await NSWorkspace.shared.openApplication(at: installed, configuration: .init())
                                    check()
                                } catch { actionError = error.localizedDescription }
                            }
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Text("Download Ollama, drag it into Applications, and open it. If you installed it from Terminal, run ollama serve.")
                        Link("Download Ollama for Mac", destination: URL(string: "https://ollama.com/download/mac")!)
                    }
                }
                Text("When Ollama is running, check the connection here to set up the Qwen model.")
            case .modelMissing:
                Label("Ollama is connected", systemImage: "checkmark.circle").font(.headline)
                Text("Download Qwen 2.5 (0.5B) once to enable move explanations. The download is about 398 MB and needs internet access.")
                if downloading {
                    ProgressView("Downloading Qwen…")
                } else {
                    Button("Download Qwen (398 MB)") { downloading = true }.buttonStyle(.borderedProminent)
                }
                DisclosureGroup("Use Terminal instead") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Run this command in Terminal. When it finishes, check the connection here.")
                        HStack {
                            Text(command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }.accessibilityLabel("Copy model download command")
                        }
                    }.padding(.vertical, 4)
                }
            case .ready:
                Label("Qwen is ready", systemImage: "checkmark.circle.fill").font(.headline)
                Text("Review a game with Stockfish. Select a move and choose Explain with Ollama.")
            }
            Divider()
            if let actionError { Text(actionError).textSelection(.enabled) }
            HStack {
                if downloading {
                    Button("Cancel download") { downloading = false; check() }
                } else {
                    Button("Check connection") { actionError = nil; check() }
                        .disabled(availability == nil)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(downloading)
            }
        }
        .padding(24).frame(width: 450, alignment: .leading)
        .interactiveDismissDisabled(downloading)
        .task(id: downloading) {
            guard downloading else { return }
            actionError = nil
            do { try await LocalOllama.shared.downloadModel() }
            catch {
                guard !Task.isCancelled else { return }
                actionError = "Download failed. " + error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            downloading = false
            check()
        }
    }
}
