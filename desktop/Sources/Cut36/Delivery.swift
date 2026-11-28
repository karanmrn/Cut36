import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
private final class Delivery: ObservableObject {
    @Published var movie: URL?
    @Published var notice = ""
    @Published var caption: String {
        didSet { UserDefaults.standard.set(caption, forKey: captionKey) }
    }
    let project: URL
    private let captionKey: String

    init(film: FilmRun) {
        project = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cut36/projects/\(film.id.uuidString)")
        captionKey = "publication.caption.\(film.id)"
        // Turn a common instructional brief into a viewer-facing caption.
        var topic = film.brief.replacingOccurrences(of: #"(?i)^(show|explain)\s+(how|why)\s+"#, with: "$2 ", options: .regularExpression)
        topic = topic.replacingOccurrences(of: #"(?i)^(make|create|generate)\s+(a |an )?(short |launch |product )?(video|film)\s+(about|for)\s+"#, with: "", options: .regularExpression)
        caption = UserDefaults.standard.string(forKey: captionKey) ?? (topic.prefix(1).uppercased() + topic.dropFirst())
        refresh()
    }

    var renders: URL { project.appendingPathComponent("renders") }

    func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: renders, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        let videos = urls.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        let latest = videos.max { date($0) < date($1) }
        if latest != movie { movie = latest }
    }

    private func date(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    func prepare(_ film: FilmRun) throws {
        try FileManager.default.createDirectory(at: renders, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("cut36-brief.json")
        try JSONEncoder().encode(film).write(to: file, options: .atomic)
    }

    func attach(_ film: FilmRun) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try prepare(film)
            let dest = renders.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
            try FileManager.default.copyItem(at: url, to: dest)
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
            notice = ""
            refresh()
        } catch { notice = error.localizedDescription }
    }
}

struct DeliveryView: View {
    let film: FilmRun
    @StateObject private var delivery: Delivery

    init(film: FilmRun) {
        self.film = film
        _delivery = StateObject(wrappedValue: Delivery(film: film))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("Finished cut").font(.title2.bold())
            if let movie = delivery.movie {
                ReferencePlayer(url: movie).id(movie)
                Text("Post caption").font(.headline)
                TextField("Write a caption for your audience", text: $delivery.caption, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.roundedBorder)
                HStack {
                    ShareLink(item: movie, message: Text(delivery.caption)) {
                        Label("Share video", systemImage: "square.and.arrow.up")
                    }.buttonStyle(.borderedProminent)
                    Button("Draft on X") {
                        var parts = URLComponents(string: "https://twitter.com/intent/tweet")
                        parts?.queryItems = [URLQueryItem(name: "text", value: delivery.caption)]
                        if let url = parts?.url {
                            NSWorkspace.shared.activateFileViewerSelecting([movie])
                            NSWorkspace.shared.open(url)
                            delivery.notice = "Your caption is in the X draft. Drag the selected video from Finder to attach it."
                        }
                    }
                    Button("Copy caption") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(delivery.caption, forType: .string)
                        delivery.notice = "Caption copied."
                    }
                }
            } else {
                Text("Add your finished video to preview it, write its caption and share it.").foregroundStyle(.secondary)
            }
            HStack {
                Button(delivery.movie == nil ? "Add finished video…" : "Add another cut…") { delivery.attach(film) }
                Button("Open render project") {
                    do {
                        try delivery.prepare(film)
                        NSWorkspace.shared.open(delivery.project)
                    } catch { delivery.notice = error.localizedDescription }
                }
            }
            if !delivery.notice.isEmpty { Text(delivery.notice).font(.callout) }
        }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in delivery.refresh() }
        .onAppear { delivery.refresh() }
    }
}
