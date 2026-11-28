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

private let signal = Color(red: 1, green: 0.42, blue: 0.28)

final class Composer: ObservableObject {
    private let defaults = UserDefaults.standard
    @Published var brief = UserDefaults.standard.string(forKey: "draft.brief") ?? "" {
        didSet { defaults.set(brief, forKey: "draft.brief") }
    }
    @Published var format = UserDefaults.standard.string(forKey: "draft.format") ?? "Auto" {
        didSet { defaults.set(format, forKey: "draft.format") }
    }
    @Published var music = UserDefaults.standard.string(forKey: "draft.music") ?? "" {
        didSet { defaults.set(music, forKey: "draft.music") }
    }
    @Published var options = false
    func load(_ film: FilmRun?) {
        brief = film?.brief ?? ""
        format = film?.format ?? "Auto"
        music = film?.music ?? ""
        options = format != "Auto" || !music.isEmpty
    }
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    @StateObject private var composer = Composer()
    private var film: FilmRun? { studio.runs.first { $0.id == studio.currentID } }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Image(systemName: "viewfinder").foregroundStyle(signal)
                    Text("Cut36").font(.system(size: 28, weight: .bold)).tracking(-1.4)
                }
                Button {
                    studio.currentID = nil
                } label: {
                    Label(composer.brief.isEmpty ? "New brief" : "Open draft", systemImage: "square.and.pencil")
                }.keyboardShortcut("n")
                Divider()
                Text("Film library").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(studio.runs) { run in
                            Button { studio.currentID = run.id } label: {
                                HStack(spacing: 10) {
                                    Rectangle().fill(studio.currentID == run.id ? signal : .clear).frame(width: 3)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(run.title).lineLimit(2)
                                        Text(run.reference.category).font(.caption).foregroundStyle(.secondary)
                                    }.padding(.vertical, 8)
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .accessibilityAddTraits(studio.currentID == run.id ? .isSelected : [])
                        }
                    }
                }
            }.padding(16).navigationSplitViewColumnWidth(min: 180, ideal: 216)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Creative director", systemImage: "aperture").font(.headline)
                    Spacer()
                    Text(film == nil ? "Brief" : "Reference").font(.caption.monospaced()).foregroundStyle(.secondary)
                }.padding(.horizontal, 28).padding(.vertical, 14)
                Divider()
                if let film {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(film.reference.title).font(.system(size: 32, weight: .semibold)).tracking(-1)
                            ReferencePlayer(url: studio.referenceURL(film.reference)).id(film.reference.file)
                            Label("Director’s edit notes", systemImage: "text.alignleft").font(.headline)
                            Text(film.reference.recipe).textSelection(.enabled)
                            Divider()
                            Text(film.brief).font(.body.italic()).textSelection(.enabled)
                            if let reason = film.matchReason { Text(reason).font(.callout).foregroundStyle(.secondary) }
                            if let url = URL(string: film.reference.source) { Link("Original Reel ↗", destination: url) }
                        }.padding(28).frame(maxWidth: 900, alignment: .leading)
                    }
                    Divider()
                    HStack {
                        Text("Curated reference").foregroundStyle(.secondary)
                        Spacer()
                        Button("Revise brief") { composer.load(film); studio.currentID = nil }
                            .buttonStyle(.borderedProminent)
                    }.padding(16)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            Rectangle().fill(signal).frame(width: 56, height: 5)
                            Text("What are we making?").font(.system(size: 44, weight: .bold)).tracking(-2)
                            TextField("Describe your film…", text: $composer.brief, axis: .vertical)
                                .lineLimit(3...8).textFieldStyle(.plain).font(.title3).padding(16)
                                .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 4))
                            if composer.options {
                                TextField("Song title or artist", text: $composer.music)
                                Picker("Format", selection: $composer.format) {
                                    ForEach(["Auto","Human-led","Motion graphics","Launch"], id: \.self) { Text($0) }
                                }
                            }
                            HStack {
                                Button(composer.options ? "Hide options" : "Music or format…") { composer.options.toggle() }
                                Spacer()
                                Button("Find reference") {
                                    studio.create(composer.brief, format: composer.format, music: composer.music)
                                    if studio.currentID != nil { composer.load(nil) }
                                }.buttonStyle(.borderedProminent)
                                    .keyboardShortcut(.return, modifiers: .command)
                                    .disabled(composer.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            if let error = studio.status { Text(error).foregroundStyle(signal) }
                        }.padding(32).frame(maxWidth: 780, alignment: .leading)
                    }
                }
            }.frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
        }.tint(signal)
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
