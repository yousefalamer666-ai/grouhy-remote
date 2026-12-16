import Foundation
import Network

struct Shortcut: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var link: String

    static let defaults: [Shortcut] = [
        Shortcut(name: "YouTube", link: "https://www.youtube.com"),
        Shortcut(name: "Netflix", link: "https://www.netflix.com/title"),
        Shortcut(name: "Shahid", link: "https://shahid.mbc.net"),
        Shortcut(name: "Prime Video", link: "https://app.primevideo.com")
    ]
}

final class AppStore: ObservableObject {
    @Published var host: String?
    @Published var tvName: String
    @Published var state: RemoteSession.State = .disconnected
    @Published var shortcuts: [Shortcut]

    private var session: RemoteSession?
    private let defaults = UserDefaults.standard

    init() {
        host = defaults.string(forKey: "tvHost")
        tvName = defaults.string(forKey: "tvName") ?? "شاشة جروهي"
        if let data = defaults.data(forKey: "shortcuts"),
           let saved = try? JSONDecoder().decode([Shortcut].self, from: data) {
            shortcuts = saved
        } else {
            shortcuts = Shortcut.defaults
        }
        connect()
    }

    var statusText: String {
        switch state {
        case .connected: return "متوصل"
        case .connecting: return "بيتوصل..."
        case .disconnected: return "مش متوصل"
        case .needsPairing: return "محتاج اقتران"
        }
    }

    func connect() {
        guard let host else { return }
        session?.stop()
        guard let id = try? CertManager.shared.identity() else {
            state = .needsPairing
            return
        }
        let s = RemoteSession(host: host, identity: id)
        s.onState = { [weak self] st in self?.state = st }
        session = s
        s.start()
    }

    func resume() {
        if host != nil, state == .disconnected { connect() }
    }

    func pause() {
        session?.stop()
    }

    func paired(host: String, name: String) {
        self.host = host
        tvName = name
        defaults.set(host, forKey: "tvHost")
        defaults.set(name, forKey: "tvName")
        state = .disconnected
        connect()
    }

    func forget() {
        session?.stop()
        session = nil
        host = nil
        defaults.removeObject(forKey: "tvHost")
        state = .disconnected
    }

    // MARK: - Commands
    func key(_ k: Key) { session?.key(k.rawValue) }
    func open(_ link: String) { session?.openLink(link) }
    func sendText(_ text: String) { session?.sendText(text) }

    // MARK: - Shortcuts
    func addShortcut(name: String, link: String) {
        shortcuts.append(Shortcut(name: name, link: link.trimmingCharacters(in: .whitespaces)))
        saveShortcuts()
    }

    func remove(_ s: Shortcut) {
        shortcuts.removeAll { $0.id == s.id }
        saveShortcuts()
    }

    private func saveShortcuts() {
        if let data = try? JSONEncoder().encode(shortcuts) {
            defaults.set(data, forKey: "shortcuts")
        }
    }
}

/// Finds Android TVs on the Wi-Fi via Bonjour.
final class TVDiscovery: ObservableObject {
    struct Found: Identifiable, Hashable {
        let id: String
        let name: String
        let host: String
    }

    @Published var found: [Found] = []
    private var browser: NWBrowser?
    private var resolvers: [String: NWConnection] = [:]

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_androidtvremote2._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                results.forEach { self?.resolve($0.endpoint) }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolvers.values.forEach { $0.cancel() }
        resolvers.removeAll()
    }

    private func resolve(_ endpoint: NWEndpoint) {
        guard case let .service(name, _, _, _) = endpoint,
              resolvers[name] == nil,
              !found.contains(where: { $0.id == name }) else { return }

        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let c = NWConnection(to: endpoint, using: params)
        resolvers[name] = c
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self, let c else { return }
            switch st {
            case .ready:
                if case let .hostPort(host, _) = c.currentPath?.remoteEndpoint {
                    var h = "\(host)"
                    if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
                    if !self.found.contains(where: { $0.id == name }) {
                        self.found.append(Found(id: name, name: name, host: h))
                    }
                }
                c.cancel()
                self.resolvers[name] = nil
            case .failed, .cancelled:
                self.resolvers[name] = nil
            default:
                break
            }
        }
        c.start(queue: .main)
    }
}
