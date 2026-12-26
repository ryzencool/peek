import Foundation

/// Argent's devices, as its tool-server tells of them on this Mac: which it
/// has open, when each was used last, and where their screens are.
final class Argent: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?

    private struct Server: Equatable {
        let port: Int
        let token: String

        func request(_ path: String) -> URLRequest {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 10
            return request
        }
    }

    /// Where `argent` leaves word of its servers, as it finds them itself.
    private let folder: URL
    private var homes: [String: Server] = [:]
    private var names: [String: String] = [:]
    private var loop: Task<Void, Never>?

    init(folder: URL? = nil) {
        self.folder = folder
            ?? ProcessInfo.processInfo.environment["ARGENT_HOME_DIR"].map { URL(filePath: $0) }
            ?? URL.homeDirectory.appending(path: ".argent")
    }

    func start() {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let any = await self?.look() else { return }
                try? await Task.sleep(for: .seconds(any ? 1 : 3))
            }
        }
    }

    /// False when there is nothing to look at.
    private func look() async -> Bool {
        var found: [String: Server] = [:], uses: [Uses.Use] = []
        for server in servers() {
            async let usage = Self.get(server.request("/device-usage"))
            async let snapshot = Self.get(server.request("/registry/snapshot"))
            let open = Self.open(await snapshot)
            for use in Self.uses(await usage) where open.contains(use.id.lowercased()) && found[use.id] == nil {
                found[use.id] = server
                uses.append(use)
            }
        }
        homes = found
        for (id, server) in found where names[id] == nil {
            // It asks every platform's own tools: once for a device.
            if Self.kind(id) == .page { names[id] = "Chromium" } else { await learn(server) }
            if names[id] == nil { names[id] = id }
        }
        told?(uses.map { Device(id: $0.id, name: names[$0.id] ?? $0.id, kind: Self.kind($0.id)) }, uses)
        return !uses.isEmpty
    }

    private func learn(_ server: Server) async {
        let all = await Self.get(server.request("/preview/simulators"))?["simulators"] as? [[String: Any]] ?? []
        for one in all {
            if let id = one["udid"] as? String, let name = one["name"] as? String { names[id] = name }
        }
    }

    private func servers() -> [Server] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("tool-server-") && $0.pathExtension == "json" }.compactMap {
            guard let data = try? Data(contentsOf: $0),
                let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let port = m["port"] as? Int, let pid = m["pid"] as? Int32, kill(pid, 0) == 0,
                ["127.0.0.1", "localhost", "::1", "0.0.0.0"].contains(m["host"] as? String ?? "127.0.0.1")
            else { return nil }
            return Server(port: port, token: m["token"] as? String ?? "")
        }
    }

    func screen(of id: String) -> DeviceScreen {
        if Self.kind(id) == .page, let server = homes[id] { return PageScreen(id: id, port: { Self.port(id) ?? server.port }) }
        return ArgentScreen(id: id, argent: self)
    }

    /// Nil while Argent does not have it open, unless it is to be opened.
    func link(to id: String, opening: Bool = false) async -> Link? {
        guard let server = homes[id] ?? (opening ? servers().first : nil),
            let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
            let m = await Self.get(server.request("/preview/simulator-server/\(path)"))
        else { return nil }
        return Self.link(m)
    }

    /// Where a device's screen is streamed, and its touches go.
    nonisolated struct Link: Equatable, Sendable {
        let screen: URLRequest
        let touch: URLRequest
    }

    // MARK: What it says

    nonisolated static func kind(_ id: String) -> Device.Kind {
        if port(id) != nil { return .page }
        // Apple's ids are of hexadecimal digits in groups.
        return id.contains("-") && id.allSatisfy { $0.isHexDigit || $0 == "-" } ? .ios : .android
    }

    /// A page is called by the port its browser listens at.
    nonisolated static func port(_ id: String) -> Int? {
        id.hasPrefix("chromium-cdp-") ? Int(id.dropFirst("chromium-cdp-".count)) : nil
    }

    nonisolated static func uses(_ m: [String: Any]?) -> [Uses.Use] {
        (m?["devices"] as? [[String: Any]] ?? []).compactMap { one in
            guard let id = one["id"] as? String, ["ios", "android", "chromium"].contains(one["platform"] as? String),
                let last = one["lastUsedAt"] as? Double
            else { return nil }
            return Uses.Use(id: id, last: Date(timeIntervalSince1970: last / 1000), busy: one["busy"] as? Bool ?? false)
        }
    }

    /// The devices whose screens it has open, by their ids in small letters.
    nonisolated static func open(_ m: [String: Any]?) -> Set<String> {
        let services = m?["services"] as? [String: [String: Any]] ?? [:]
        return Set(services.compactMap { name, service in
            guard service["state"] as? String == "RUNNING", let colon = name.firstIndex(of: ":"),
                ["SimulatorServer", "ChromiumCdp"].contains(name[..<colon])
            else { return nil }
            return name[name.index(after: colon)...].lowercased()
        })
    }

    nonisolated static func link(_ m: [String: Any]) -> Link? {
        let here = { (key: String) -> URLRequest? in
            guard let url = (m[key] as? String).flatMap(URL.init), ["127.0.0.1", "localhost"].contains(url.host()) else { return nil }
            return URLRequest(url: url)
        }
        guard let screen = here("streamUrl"), let touch = here("wsUrl") else { return nil }
        return Link(screen: screen, touch: touch)
    }

    private nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    private nonisolated static func get(_ request: URLRequest) async -> [String: Any]? {
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
