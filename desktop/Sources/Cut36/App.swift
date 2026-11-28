import SwiftUI
import AVKit
import AppKit

@main
struct Cut36App: App {
    @StateObject private var studio = Studio()
    var body: some Scene {
        WindowGroup("Cut36") {
            Workspace(studio: studio)
                .preferredColorScheme(.dark)
                .frame(minWidth: 800, minHeight: 540)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        }.defaultSize(width: 1100, height: 720)
    }
}

final class Composer: ObservableObject {
    @Published var brief = ""
    @Published var format = "Auto"
    @Published var music = ""
    @Published var options = false
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    @StateObject private var composer = Composer()
    private let accent = Color(red: 0.86, green: 0.98, blue: 0.48)
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 18) {
                Text("CUT36").font(.system(size: 23, weight: .black, design: .rounded))
                Button { studio.currentID = nil; composer.brief = ""; composer.format = "Auto"; composer.music = ""; composer.options = false } label: {
                    Label("New film", systemImage: "square.and.pencil")
                }.keyboardShortcut("n")
                Text("FILMS").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(studio.runs) { run in
                            Button {
                                studio.currentID = run.id
                            } label: {
                                Label(run.title, systemImage: "film").lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(studio.currentID == run.id ? Color.white.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .navigationSplitViewColumnWidth(min: 170, ideal: 216)
        } detail: {
            if let run = studio.runs.first(where: { $0.id == studio.currentID }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(run.title).font(.largeTitle.bold())
                        Text(run.brief).foregroundStyle(.secondary)
                        Divider()
                        Label("Director’s reference", systemImage: "film.stack").foregroundStyle(accent)
                        Text(run.reference.title).font(.title2.bold())
                        ReferencePlayer(url: studio.referenceURL(run.reference)).id(run.reference.file)
                        if let reason = run.matchReason { Text(reason).font(.callout).foregroundStyle(.secondary) }
                        Text(run.reference.recipe).textSelection(.enabled)
                        HStack {
                            Text("Source: curated library").foregroundStyle(.secondary)
                            Spacer()
                            if let url = URL(string: run.reference.source) { Link("Original Reel ↗", destination: url) }
                        }
                    }.padding(32).frame(maxWidth: 900)
                }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    Label("Director", systemImage: "viewfinder").foregroundStyle(accent)
                    Text("What are we making?").font(.system(size: 42, weight: .semibold))
                    TextField("Describe your film…", text: $composer.brief, axis: .vertical)
                        .lineLimit(3...7).textFieldStyle(.plain).font(.title3).padding(16)
                        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
                    if composer.options || !composer.music.isEmpty { TextField("Song title or artist", text: $composer.music) }
                    HStack {
                        Button(composer.options ? "Hide options" : "+ Music or format") { composer.options.toggle() }
                        if composer.options || composer.format != "Auto" {
                            Picker("Format", selection: $composer.format) {
                                ForEach(["Auto", "Human-led", "Motion graphics", "Launch"], id: \.self) { Text($0) }
                            }.labelsHidden().frame(width: 140)
                        }
                        Spacer()
                        Button("Find reference") { studio.create(composer.brief, format: composer.format, music: composer.music) }
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(composer.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let error = studio.status { Text(error).foregroundStyle(.red) }
                }.padding(40).frame(maxWidth: 760)
            }
        }.tint(accent)
    }
}

final class Playback: ObservableObject {
    @Published var player: AVPlayer?
}

struct ReferencePlayer: View {
    let url: URL?
    @StateObject private var playback = Playback()
    var body: some View {
        Group {
            if let player = playback.player { MovieView(player: player) }
            else { Text("Reference video unavailable in this checkout.") }
        }
        .frame(maxWidth: .infinity).frame(height: 320).background(.black, in: RoundedRectangle(cornerRadius: 12))
        .onAppear {
            if let url { playback.player = AVPlayer(url: url) }
        }
        .onDisappear { playback.player?.pause() }
    }
}

/// Host the native macOS player directly so opening a saved film also works
/// on systems where the AVKit SwiftUI overlay fails during view creation.
private struct MovieView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
