import AppKit
import AVKit
import SwiftUI
import WebKit

@MainActor
final class FilmService: ObservableObject {
    private(set) static var address = URL(string: "http://127.0.0.1:8765")!
    @Published var connected = false
    @Published var busy = false
    @Published var status = ""
    private var server: Process?

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Finder launches use a minimal PATH, even for tools installed by Homebrew.
        env["PATH"] = [env["PATH"] ?? "", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        return env
    }

    func existingService() async -> Bool {
        var request = URLRequest(url: Self.address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
        request.httpMethod = "GET"
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let page = String(data: data, encoding: .utf8) else { return false }
        if let expected = Bundle.main.resourceURL?.appendingPathComponent("competition/studio_web/index.html"),
           let bundled = try? Data(contentsOf: expected) { return data == bundled }
        return page.contains("brief-form") && page.contains("studio.js")
    }

    private func rootDirectory() async throws -> URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let resources = Bundle.main.resourceURL
        let bundled = resources?.appendingPathComponent("competition")
        let setup = resources?.appendingPathComponent("prepare-runtime.sh")
        let managed = environment["CUT36_RUNTIME_DIR"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent("Library/Application Support/Cut36/competition")
        let current = managed.appendingPathComponent("current")
        let override = environment["CUT36_HARNESS_ROOT"].map { URL(fileURLWithPath: $0) }
        func valid(_ root: URL) -> Bool {
            fm.fileExists(atPath: root.appendingPathComponent("studio.py").path)
            && fm.isExecutableFile(atPath: root.appendingPathComponent(".venv/bin/python").path)
        }
        if let override, valid(override) { return override }
        if let bundled, let setup, fm.fileExists(atPath: setup.path) {
            let revision = try Data(contentsOf: bundled.appendingPathComponent("REVISION"))
            if valid(current), (try? Data(contentsOf: current.appendingPathComponent("REVISION"))) == revision { return current }
            status = "Preparing the studio for this Mac. First setup may take several minutes."
            let env = environment
            try await Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = [setup.path, bundled.path]
                process.environment = env
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 { throw StudioFailure.setup }
            }.value
            if valid(current) { return current }
        }
        let checkout = home.appendingPathComponent("no-slop-allowed")
        if valid(checkout) { return checkout }
        if valid(current) { return current }
        throw StudioFailure.setup
    }

    func connect(_ key: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if await existingService() { connected = true; return }
        let credential = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !credential.isEmpty || environment["FAL_KEY"]?.isEmpty == false else {
            status = "Enter your fal key to generate a film, or open the offline workspace."
            return
        }
        do {
            let root = try await rootDirectory()
            var env = environment
            if !credential.isEmpty { env["FAL_KEY"] = credential }
            env["PATH"] = root.appendingPathComponent(".venv/bin").path + ":" + (env["PATH"] ?? "")
            let child = Process()
            child.executableURL = root.appendingPathComponent(".venv/bin/python")
            let handshake = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: handshake, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: handshake) }
            let portFile = handshake.appendingPathComponent("port")
            // Let the OS choose a private loopback port if another version owns the usual one.
            child.arguments = ["-c", """
            import errno, os, sys
            from pathlib import Path
            from studio import ROOT, StudioServer
            jobs = os.environ.get("CUT36_JOBS_DIR") or ROOT / "outputs" / ".studio"
            try:
                studio = StudioServer(ROOT / "run.py", jobs, port=8765)
            except OSError as error:
                if error.errno != errno.EADDRINUSE:
                    raise
                studio = StudioServer(ROOT / "run.py", jobs, port=0)
            with studio:
                Path(sys.argv[1]).write_text(str(studio.server_port))
                studio.serve_forever()
            """, portFile.path]
            child.currentDirectoryURL = root
            child.environment = env
            child.standardInput = FileHandle.nullDevice
            try child.run()
            server = child
            child.terminationHandler = { [weak self] exited in
                Task { @MainActor in
                    guard let self, self.server === exited else { return }
                    self.server = nil
                    self.connected = false
                    self.status = "The studio stopped. Reconnect to continue."
                }
            }
            status = "Opening your studio…"
            for _ in 0..<45 {
                if let text = try? String(contentsOf: portFile, encoding: .utf8), let port = UInt16(text),
                   port > 0, let url = URL(string: "http://127.0.0.1:\(port)") {
                    Self.address = url
                    if await existingService() { connected = true; return }
                }
                if !child.isRunning { break }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            if child.isRunning { child.terminate() }
            throw StudioFailure.start
        } catch { status = error.localizedDescription }
    }

    func stopOwnedService() {
        if let server, server.isRunning { server.terminate() }
    }
}

private enum StudioFailure: LocalizedError {
    case setup, start
    var errorDescription: String? {
        switch self {
        case .setup: return "Studio setup could not finish. Check your internet connection and try again."
        case .start: return "The studio could not start. Reopen Cut36 and try again."
        }
    }
}

private final class HomeState: ObservableObject {
    @Published var workspace = false
    @Published var key = ""
    @Published var preview = false
}

struct FilmHome: View {
    @ObservedObject var studio: Studio
    @ObservedObject var service: FilmService
    @StateObject private var state = HomeState()
    private let ink = Color(red: 0.09, green: 0.095, blue: 0.09)
    private let stock = Color(red: 0.975, green: 0.968, blue: 0.941)

    var body: some View {
        Group {
            if state.workspace { Workspace(studio: studio) }
            else if service.connected { StudioBrowser(url: FilmService.address) }
            else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("CUT36").font(.system(size: 24, weight: .black)).tracking(-1)
                        Spacer()
                        Text("From brief\nto first cut.").font(.system(size: 57, weight: .bold)).tracking(-3).fixedSize(horizontal: false, vertical: true)
                        Text("Direct a portrait film with original footage, sound and a cut you can share.").font(.title3).foregroundStyle(.secondary)
                        SecureField("fal API key", text: $state.key)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .onSubmit { connect() }
                        HStack {
                            Button(service.busy ? "Preparing studio…" : "Open film studio") { connect() }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .tint(ink).disabled(service.busy).keyboardShortcut(.defaultAction)
                            if service.busy { ProgressView().controlSize(.small) }
                        }
                        Text(service.status.isEmpty ? "Your key stays on this Mac for this session." : service.status)
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open offline workspace") { state.workspace = true }.buttonStyle(.link)
                    }.padding(36).frame(maxWidth: .infinity, alignment: .leading)
                    ZStack(alignment: .bottomLeading) {
                        if let file = Bundle.module.url(forResource: "cafe-preview", withExtension: "jpg"),
                           let poster = NSImage(contentsOf: file) {
                            GeometryReader { proxy in
                                Image(nsImage: poster).resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                            }
                        }
                        LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Minor Figures").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                            Button { state.preview = true } label: {
                                Label("Play sample · 12 sec", systemImage: "play.fill")
                            }.controlSize(.large)
                        }.padding(30)
                    }.frame(maxWidth: .infinity)
                }.background(stock).foregroundStyle(ink)
            }
        }
        .toolbar {
            if state.workspace || service.connected {
                Button(state.workspace ? "Film studio" : "Offline workspace") { state.workspace.toggle() }
            }
        }.task {
            if await service.existingService() { service.connected = true }
            else if ProcessInfo.processInfo.environment["FAL_KEY"]?.isEmpty == false { connect() }
        }.sheet(isPresented: $state.preview) {
            SampleFilm()
        }.onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in service.stopOwnedService() }
    }

    private func connect() {
        let supplied = state.key
        Task {
            await service.connect(supplied)
            if service.connected { state.key = "" }
        }
    }
}

private struct SampleFilm: View {
    @Environment(\.dismiss) var dismiss
    private let player = Bundle.module.url(forResource: "cafe-preview", withExtension: "mp4").map(AVPlayer.init(url:))
    var body: some View {
        VStack(alignment: .trailing) {
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            VideoPlayer(player: player).frame(width: 315, height: 520)
        }.padding(12).onAppear {
            player?.play()
        }.onDisappear { player?.pause() }
    }
}

private struct StudioBrowser: NSViewRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(origin: url) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: config)
        view.uiDelegate = context.coordinator
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate, WKDownloadDelegate {
        let origin: URL
        init(origin: URL) { self.origin = origin }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port {
                if action.shouldPerformDownload { decisionHandler(.download); return }
                if action.targetFrame == nil {
                    NSWorkspace.shared.open(url)
                    decisionHandler(.cancel)
                } else { decisionHandler(.allow) }
            } else {
                if url.scheme == "https", action.navigationType == .linkActivated || action.targetFrame == nil {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }
        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }
        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.begin { result in completionHandler(result == .OK ? panel.url : nil) }
        }
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
        }
    }
}
