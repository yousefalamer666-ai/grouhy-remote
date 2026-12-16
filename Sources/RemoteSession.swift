import Foundation
import Network
import Security

/// Android key codes (same numbers the TV protocol uses).
enum Key: Int {
    case home = 3, back = 4
    case num0 = 7, num1, num2, num3, num4, num5, num6, num7, num8, num9
    case up = 19, down = 20, left = 21, right = 22, center = 23
    case volUp = 24, volDown = 25, power = 26
    case enter = 66, del = 67, menu = 82, search = 84, space = 62, tab = 61
    case playPause = 85, next = 87, previous = 88, rewind = 89, forward = 90
    case mute = 164, chUp = 166, chDown = 167
    case settings = 176, input = 178
}

/// Remote control channel on port 6466.
final class RemoteSession {
    enum State { case disconnected, connecting, connected, needsPairing }

    var onState: ((State) -> Void)?

    private let host: String
    private let identity: SecIdentity
    private var conn: FramedConnection?
    private var running = false
    private var everConnected = false
    private var imeCounter = 0
    private var fieldCounter = 0
    private var lastPing = Date()
    private var timer: Timer?

    private(set) var state: State = .disconnected {
        didSet { if state != oldValue { onState?(state) } }
    }

    init(host: String, identity: SecIdentity) {
        self.host = host
        self.identity = identity
    }

    func start() {
        running = true
        connect()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.running, self.state == .connected,
                  Date().timeIntervalSince(self.lastPing) > 20 else { return }
            self.connect()
        }
    }

    func stop() {
        running = false
        timer?.invalidate()
        timer = nil
        conn?.cancel()
        conn = nil
        state = .disconnected
    }

    // MARK: - Commands

    func key(_ code: Int, direction: Int = 3) {   // 3 = SHORT press
        conn?.send(ProtoWriter.build { w in
            w.message(10) { k in
                k.int(1, code)
                k.int(2, direction)
            }
        })
    }

    func openLink(_ link: String) {
        conn?.send(ProtoWriter.build { w in
            w.message(90) { a in a.string(1, link) }
        })
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        let n = text.count
        let ic = imeCounter, fc = fieldCounter
        conn?.send(ProtoWriter.build { w in
            w.message(21) { b in
                b.int(1, ic)
                b.int(2, fc)
                b.message(3) { e in
                    e.int(1, 1)
                    e.message(2) { t in
                        t.int(1, n - 1)
                        t.int(2, n - 1)
                        t.string(3, text)
                    }
                }
            }
        })
    }

    // MARK: - Connection

    private func connect() {
        conn?.cancel()
        state = .connecting
        let c = FramedConnection(host: host, port: 6466, identity: identity)
        c.onReady = { [weak self] in self?.lastPing = Date() }
        c.onMessage = { [weak self] d in self?.handle(d) }
        c.onClosed = { [weak self, weak c] err in
            guard let self, let c, c === self.conn, self.running else { return }
            if let nw = err as? NWError, case .tls(_) = nw, !self.everConnected {
                // TV doesn't recognise our certificate -> needs pairing again.
                self.running = false
                self.state = .needsPairing
                return
            }
            self.state = .connecting
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.running else { return }
                self.connect()
            }
        }
        conn = c
        c.start()
    }

    private func handle(_ d: Data) {
        guard let m = ProtoMessage.parse(d) else { return }

        if m.has(1) {   // RemoteConfigure from TV -> answer with ours
            conn?.send(ProtoWriter.build { w in
                w.message(1) { c in
                    c.int(1, 622)
                    c.message(2) { i in
                        i.string(1, "iPhone")
                        i.string(2, "Apple")
                        i.int(3, 1)
                        i.string(4, "1")
                        i.string(5, "atvremote")
                        i.string(6, "1.0.0")
                    }
                }
            })
        }
        if m.has(2) {   // RemoteSetActive
            conn?.send(ProtoWriter.build { w in
                w.message(2) { a in a.int(1, 622) }
            })
            everConnected = true
            lastPing = Date()
            state = .connected
        }
        if let ping = m.msg(8) {
            lastPing = Date()
            let v = ping.int(1) ?? 0
            conn?.send(ProtoWriter.build { w in
                w.message(9) { p in p.int(1, v) }
            })
        }
        if let ime = m.msg(20), let tf = ime.msg(2), let c = tf.int(1) {
            fieldCounter = c
        }
        if let edit = m.msg(21) {
            imeCounter = edit.int(1) ?? imeCounter
            fieldCounter = edit.int(2) ?? fieldCounter
        }
    }
}
