import Foundation
import Network
import Darwin

/// A single opt-in, LAN-bound pairing session. Each restart issues a fresh capability URL.
/// All listener, connection and job state is serialized on the main actor.
@MainActor
final class PhoneCompanion: ObservableObject {
    @Published var showingPanel = false
    @Published private(set) var link: URL?
    @Published private(set) var status = ""
    @Published private(set) var starting = false

    private var listener: NWListener?
    private var key = ""
    private var host = ""
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var task: Task<Void, Never>?
    private var jobs: [UUID: Job] = [:]
    private var studio: Studio?

    private struct Job {
        var state: String
        var file: URL?
        var note = ""
    }

    func start(studio: Studio) {
        guard listener == nil else { return }
        guard let address = Self.lanAddress() else {
            status = "Connect this Mac and your phone to the same private Wi-Fi network."
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: .any)
            let server = try NWListener(using: parameters)
            self.studio = studio
            key = UUID().uuidString + UUID().uuidString
            listener = server
            starting = true
            status = "Starting phone access…"
            server.stateUpdateHandler = { [weak self, weak server] state in
                MainActor.assumeIsolated {
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        guard let port = server.port else { self.stop(); return }
                        self.host = "\(address):\(port.rawValue)"
                        self.link = URL(string: "http://\(self.host)/\(self.key)/")
                        self.status = "Scan with your phone’s camera on the same trusted Wi-Fi."
                        self.starting = false
                    case .failed(let error):
                        self.stop()
                        self.status = "Phone access failed. Check Local Network permission. \(error.localizedDescription)"
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                MainActor.assumeIsolated {
                    guard let self, self.listener === server, self.connections.count < 12 else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection)
                }
            }
            server.start(queue: .main)
        } catch {
            stop()
            status = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        task?.cancel()
        task = nil
        jobs.removeAll()
        link = nil
        key = ""
        host = ""
        starting = false
        status = ""
        studio = nil
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.connections[id] = nil
                default: break
                }
            }
        }
        connection.start(queue: .main)
        // Only small local requests are accepted, and slow readers release their slot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak connection] in connection?.cancel() }
        receive(connection, accumulated: Data())
    }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] chunk, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, error == nil, let chunk, !chunk.isEmpty else { connection.cancel(); return }
                var data = accumulated
                data.append(chunk)
                guard data.count <= 24576 else { self.reply(connection, 413); return }
                let separator = Data("\r\n\r\n".utf8)
                if let range = data.range(of: separator) {
                    guard let headers = String(data: data.prefix(upTo: range.lowerBound), encoding: .utf8) else {
                        self.reply(connection, 400); return
                    }
                    let lines = headers.components(separatedBy: "\r\n")
                    let request = lines[0].split(separator: " ")
                    var fields: [String: String] = [:]
                    for line in lines.dropFirst() {
                        guard let colon = line.firstIndex(of: ":") else { self.reply(connection, 400); return }
                        let name = line[..<colon].lowercased()
                        guard fields[name] == nil else { self.reply(connection, 400); return }
                        fields[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    }
                    guard request.count == 3, fields["transfer-encoding"] == nil,
                          let length = Int(fields["content-length"] ?? "0"), (0...8192).contains(length) else {
                        self.reply(connection, 400); return
                    }
                    let body = data.suffix(from: range.upperBound)
                    if body.count == length {
                        self.route(connection, method: String(request[0]), path: String(request[1]), fields: fields, body: Data(body))
                        return
                    }
                    if body.count > length { self.reply(connection, 400); return }
                }
                if complete { self.reply(connection, 400) } else { self.receive(connection, accumulated: data) }
            }
        }

    }

    private func route(_ connection: NWConnection, method: String, path: String, fields: [String: String], body: Data) {
        let prefix = "/\(key)/"
        guard !key.isEmpty, fields["host"] == host, path.hasPrefix(prefix) else { reply(connection, 404); return }
        if let origin = fields["origin"], origin != "http://\(host)" { reply(connection, 403); return }
        let route = String(path.dropFirst(prefix.count))
        if method == "GET", route.isEmpty {
            guard let url = Bundle.module.url(forResource: "phone", withExtension: "html"),
                  let html = try? Data(contentsOf: url) else { reply(connection, 500); return }
            reply(connection, 200, data: html, type: "text/html; charset=utf-8")
        } else if method == "POST", route == "jobs" {
            guard fields["content-type"]?.hasPrefix("application/json") == true,
                  let form = try? JSONDecoder().decode([String: String].self, from: body),
                  let brief = form["brief"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !brief.isEmpty, brief.utf16.count <= 220 else { reply(connection, 400); return }
            guard task == nil else { reply(connection, 409); return }
            guard let studio else { reply(connection, 503); return }
            if jobs.count >= 64 { reply(connection, 429); return }
            let previous = studio.runs.first?.id
            studio.create(brief, format: "Auto")
            guard let film = studio.runs.first, film.id != previous else { reply(connection, 503); return }
            let renders = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Cut36/projects/\(film.id.uuidString)/renders")
            let file = renders.appendingPathComponent("cut36.mp4")
            let session = key
            jobs[film.id] = Job(state: "rendering")
            task = Task {
                do {
                    try FileManager.default.createDirectory(at: renders, withIntermediateDirectories: true)
                    try await OriginalCut.render(brief: film.brief, format: film.reference.category, to: file)
                    guard self.key == session else { return }
                    self.jobs[film.id] = Job(state: "ready", file: file)
                } catch {
                    guard self.key == session else { return }
                    self.jobs[film.id] = Job(state: "failed", note: error.localizedDescription)
                }
                self.task = nil
            }
            json(connection, 202, ["id": film.id.uuidString])
        } else if method == "GET" {
            let parts = route.split(separator: "/")
            guard parts.count >= 2, parts[0] == "jobs", let id = UUID(uuidString: String(parts[1])), let job = jobs[id] else {
                reply(connection, 404); return
            }
            if parts.count == 2 {
                json(connection, 200, ["state": job.state, "note": job.note])
            } else if parts.count == 3, parts[2] == "movie", let file = job.file,
                      let data = try? Data(contentsOf: file, options: .mappedIfSafe) {
                reply(connection, 200, data: data, type: "video/mp4")
            } else { reply(connection, 404) }
        } else { reply(connection, 404) }
    }

    private func json(_ connection: NWConnection, _ code: Int, _ object: [String: String]) {
        reply(connection, code, data: (try? JSONEncoder().encode(object)) ?? Data(), type: "application/json")
    }

    private func reply(_ connection: NWConnection, _ code: Int, data: Data = Data(), type: String = "text/plain") {
        let reason = HTTPURLResponse.localizedString(forStatusCode: code)
        let headers = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(data.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nContent-Security-Policy: default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; media-src blob:; frame-ancestors 'none'; base-uri 'none'\r\n\r\n"
        connection.send(content: Data(headers.utf8) + data, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Prefer a physical Ethernet/Wi-Fi adapter with a private v4 address.
    private static func lanAddress() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(first) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard String(cString: ifa.ifa_name).hasPrefix("en"), ifa.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = ifa.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let value = String(cString: buffer)
            let p = value.split(separator: ".").compactMap { Int($0) }
            guard p.count == 4 else { continue }
            if p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1])) { return value }
        }
        return nil
    }
}
