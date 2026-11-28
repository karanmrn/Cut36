import Foundation
import Combine

struct Reference: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let source: String
    let file: String
    let recipe: String
    let category: String
    let essence: String
    let audio: String?
}

struct FilmRun: Identifiable, Codable, Hashable {
    let id: UUID
    let title: String
    let brief: String
    let format: String
    let createdAt: Date
    let reference: Reference
    let music: String?
    let matchReason: String?
}

@MainActor
final class Studio: ObservableObject {
    @Published private(set) var runs: [FilmRun] = []
    @Published var currentID: UUID?
    @Published private(set) var status: String?
    private let catalogueDirectory: URL
    private let historyFile: URL
    private var references: [Reference] = []
    private var historyIsReadable = true
    var catalogueCount: Int { references.count }

    init(root: URL? = nil, storage: URL? = nil) {
        let manager = FileManager.default
        let configuredRoot = ProcessInfo.processInfo.environment["CUT36_ROOT"].map { URL(fileURLWithPath: $0) }
        let bundledRoot = Bundle.main.url(forResource: "checkout", withExtension: nil)?.resolvingSymlinksInPath()
        var directory = root ?? configuredRoot ?? bundledRoot ?? URL(fileURLWithPath: manager.currentDirectoryPath)
        if root == nil && configuredRoot == nil {
            while directory.path != "/" {
                if manager.fileExists(atPath: directory.appendingPathComponent("references/reel-data.json").path) { break }
                directory.deleteLastPathComponent()
            }
        }
        catalogueDirectory = directory.appendingPathComponent("references", isDirectory: true)
        let support = storage ?? manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cut36", isDirectory: true)
        historyFile = support.appendingPathComponent("runs.json")

        var messages: [String] = []
        do {
            references = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: catalogueDirectory.appendingPathComponent("reel-data.json")))
            if references.isEmpty { messages.append("The reference catalogue is empty.") }
        } catch {
            messages.append("Could not load the catalogue. Set CUT36_ROOT to your Cut36 checkout.")
        }
        if manager.fileExists(atPath: historyFile.path) {
            do {
                runs = try JSONDecoder().decode([FilmRun].self, from: Data(contentsOf: historyFile))
                currentID = runs.first?.id
            } catch {
                historyIsReadable = false
                messages.append("Could not read saved runs at \(historyFile.path). Recover this file to resume saving.")
            }
        }
        status = messages.isEmpty ? nil : messages.joined(separator: " ")
    }

    func referenceURL(_ reference: Reference) -> URL? {
        let media = catalogueDirectory.appendingPathComponent(reference.file).standardizedFileURL
        guard media.path.hasPrefix(catalogueDirectory.standardizedFileURL.path + "/"),
              FileManager.default.isReadableFile(atPath: media.path) else { return nil }
        return media
    }

    func create(_ brief: String, format: String, music: String = "") {
        let prompt = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { status = "Enter a creative brief."; return }
        guard historyIsReadable else { return }
        guard !references.isEmpty else { status = "Load the Cut36 reference catalogue before creating a run."; return }

        let label = format.lowercased()
        let filter = ["human", "motion", "launch"].first { label.contains($0) }
        var candidates = references.filter { reference in
            filter.map { reference.category.lowercased().contains($0) } ?? true
        }
        guard !candidates.isEmpty else { status = "No catalogue references match this format."; return }

        let track = music.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes: [String] = []
        if !track.isEmpty {
            let requested = Self.tokens(track)
            let matches = candidates.filter { reference in
                guard let audio = reference.audio, audio.lowercased() != "original audio", !requested.isEmpty else { return false }
                return requested.isSubset(of: Self.tokens(audio))
            }
            if matches.isEmpty { notes.append("No catalogue audio label matches the requested music.") }
            else { candidates = matches; notes.append("Matched the requested audio label.") }
        }

        var terms = Self.tokens(prompt)
        let concepts = [("toothbrush", ["mechanism", "drill"]), ("bakery", ["launch"]), ("founder", ["launch"]), ("talking", ["presenter"]), ("typography", ["glyph"]), ("animated", ["animation"])]
        for (term, related) in concepts where terms.contains(term) { terms.formUnion(related) }
        func relevance(_ item: Reference) -> Int {
            let heading = Self.tokens(item.title + " " + item.category)
            let description = Self.tokens(item.essence + " " + item.recipe)
            return 3 * terms.intersection(heading).count + terms.intersection(description).count
        }
        let selected = candidates.sorted { left, right in
            let leftScore = relevance(left), rightScore = relevance(right)
            return leftScore == rightScore ? left.id < right.id : leftScore > rightScore
        }[0]
        if filter != nil { notes.append("Filtered by \(format).") }
        notes.append(relevance(selected) > 0 ? "Matched the brief against catalogue titles and editing techniques." : "Used a catalogue fallback with no matching brief terms.")

        let run = FilmRun(id: UUID(), title: String(prompt.prefix(64)), brief: prompt, format: format,
                          createdAt: Date(), reference: selected, music: track.isEmpty ? nil : track,
                          matchReason: notes.joined(separator: " "))
        do {
            let updated = [run] + runs
            try FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: historyFile, options: .atomic)
            runs = updated
            currentID = run.id
            status = nil
        } catch {
            status = "Could not save this run: \(error.localizedDescription)"
        }
    }

    private static func tokens(_ text: String) -> Set<String> {
        let values = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        let stop: Set<String> = ["the", "with", "make", "about", "and", "for", "from", "video", "that", "this", "short"]
        return Set(values.filter { $0.count > 2 }).subtracting(stop)
    }
}
