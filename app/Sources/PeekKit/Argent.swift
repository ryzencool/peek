import Foundation

/// Argent's devices, as its tool-server tells of them on this Mac: which it
/// has open, when each was used last, and where their screens are.
final class Argent: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?

    private struct Server: Equatable {
        let port: Int
        let token: String

        func request(_ path: String, scheme: String = "http") -> URLRequest {
            var request = URLRequest(url: URL(string: "\(scheme)://127.0.0.1:\(port)\(path)")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 10
            return request
        }
    }

    /// Where `argent` leaves word of its servers, as it finds them itself.
    private let folder: URL
    private var homes: [String: Server] = [:]
    private var names: [String: String] = [:]
    private var lastUse: [String: Date] = [:]
    /// Those whose accessibility service runs: it knows how they are turned.
    private var turning: Set<String> = []
    private var links: [String: (link: DeviceLink, at: Date)] = [:]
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
        var found: [String: Server] = [:], uses: [Uses.Use] = [], turning: Set<String> = []
        for server in servers() {
            async let usage = Self.get(server.request("/device-usage"))
            async let snapshot = Self.get(server.request("/registry/snapshot"))
            let services = await snapshot, open = Self.open(services)
            turning.formUnion(Self.open(services, ["AXService"]))
            for use in Self.uses(await usage) where open.contains(use.id.lowercased()) && found[use.id] == nil {
                found[use.id] = server
                uses.append(use)
            }
        }
        homes = found
        self.turning = turning
        for use in uses { lastUse[use.id] = use.last }
        for (id, server) in found where names[id] == nil {
            // It asks every platform's own tools: once for a device.
            if Self.isPage(id) { names[id] = "Chromium" } else { await learn(server) }
            if names[id] == nil { names[id] = id }
        }
        told?(uses.map { Device(id: $0.id, name: names[$0.id] ?? $0.id) }, uses)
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

    func link(to id: String, afresh: Bool) async -> DeviceLink? {
        // Asked again soon after the device was used, else now and then: the
        // answer about its turn takes the device a moment of work.
        if !afresh, let known = links[id], homes[id] != nil {
            let ago = Date.now.timeIntervalSince(known.at)
            if ago < 3 || ago < 10 && lastUse[id] ?? .distantPast < known.at { return known.link }
        }
        let asked = Date.now
        let link = await ask(id)
        links[id] = link.map { ($0, asked) }
        return link
    }

    private func ask(_ id: String) async -> DeviceLink? {
        guard let server = homes[id], let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        if Self.isPage(id) {
            let page = "/chromium-server/\(path)"
            return DeviceLink(
                kind: .chromium, screen: server.request(page + "/stream.mjpeg"), touch: server.request(page + "/ws", scheme: "ws"))
        }
        guard let m = await Self.get(server.request("/preview/simulator-server/\(path)")) else { return nil }
        var link = Self.link(m)
        link?.turn = links[id]?.link.turn ?? .none
        // A simulator's id; a phone would have to start a service to answer.
        if UUID(uuidString: id) != nil, turning.contains(id.lowercased()),
            let turn = Self.turn(await Self.get(server.request("/preview/describe/\(path)")))
        {
            link?.turn = turn
        }
        return link
    }

    // MARK: What it says

    nonisolated static func isPage(_ id: String) -> Bool { id.hasPrefix("chromium") }

    nonisolated static func uses(_ m: [String: Any]?) -> [Uses.Use] {
        (m?["devices"] as? [[String: Any]] ?? []).compactMap { one in
            guard let id = one["id"] as? String, ["ios", "android", "chromium"].contains(one["platform"] as? String),
                let last = one["lastUsedAt"] as? Double
            else { return nil }
            return Uses.Use(id: id, last: Date(timeIntervalSince1970: last / 1000), busy: one["busy"] as? Bool ?? false)
        }
    }

    /// The devices whose screens it has open, by their ids in small letters.
    nonisolated static func open(
        _ m: [String: Any]?, _ kinds: Set<String> = ["SimulatorServer", "ChromiumCdp"]
    ) -> Set<String> {
        let services = m?["services"] as? [String: [String: Any]] ?? [:]
        return Set(services.compactMap { name, service in
            guard service["state"] as? String == "RUNNING", let colon = name.firstIndex(of: ":"),
                kinds.contains(String(name[..<colon]))
            else { return nil }
            return name[name.index(after: colon)...].lowercased()
        })
    }

    nonisolated static func turn(_ m: [String: Any]?) -> Turn? {
        switch m?["uiOrientation"] as? String {
        case "portrait": Turn.none
        case "landscapeLeft": .right
        case "portraitUpsideDown": .half
        case "landscapeRight": .left
        default: nil
        }
    }

    nonisolated static func link(_ m: [String: Any]) -> DeviceLink? {
        let here = { (key: String) -> URLRequest? in
            guard let url = (m[key] as? String).flatMap(URL.init), ["127.0.0.1", "localhost"].contains(url.host()) else { return nil }
            return URLRequest(url: url)
        }
        guard let screen = here("streamUrl"), let touch = here("wsUrl"), let id = m["udid"] as? String else { return nil }
        // Apple's ids are of hexadecimal digits in groups.
        let apple = id.contains("-") && id.allSatisfy { $0.isHexDigit || $0 == "-" }
        return DeviceLink(
            kind: apple ? .ios : .android, screen: screen, touch: touch,
            panel: m["foldable"] as? Bool == true ? m["activeScreen"] as? Int : nil)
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
