import Foundation
import Security
import CryptoKit

/// Pairing on port 6467: the TV shows a 6-character code that the user types on the phone.
final class PairingSession {
    var onNeedCode: (() -> Void)?
    var onCodeRejected: ((String) -> Void)?
    var onFailed: ((String) -> Void)?
    var onSuccess: (() -> Void)?

    private let conn: FramedConnection
    private let identity: SecIdentity
    private var done = false

    init(host: String, identity: SecIdentity) {
        self.identity = identity
        conn = FramedConnection(host: host, port: 6467, identity: identity)
    }

    func start() {
        conn.onReady = { [weak self] in
            self?.send { w in
                w.message(10) { r in
                    r.string(1, "atvremote")
                    r.string(2, "iPhone")
                }
            }
        }
        conn.onMessage = { [weak self] d in self?.handle(d) }
        conn.onClosed = { [weak self] err in
            guard let self, !self.done else { return }
            self.done = true
            var text = "مقدرتش أوصل للشاشة. اتأكد إن الموبايل والشاشة على نفس الواي فاي وإن الشاشة شغالة."
            if let err { text += "\n(\(err.localizedDescription))" }
            self.onFailed?(text)
        }
        conn.start()
    }

    func cancel() {
        done = true
        conn.cancel()
    }

    func submit(code raw: String) {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 6, let codeBytes = Data(hex: code) else {
            onCodeRejected?("الكود لازم يكون 6 حروف/أرقام زي اللي على الشاشة")
            return
        }
        var priv: SecKey?
        guard SecIdentityCopyPrivateKey(identity, &priv) == errSecSuccess, let priv,
              let clientPub = SecKeyCopyPublicKey(priv),
              let client = RSAKeyParts.get(clientPub),
              let serverCert = conn.serverCertificate,
              let serverPub = SecCertificateCopyKey(serverCert),
              let server = RSAKeyParts.get(serverPub) else {
            onFailed?("مقدرتش أقرا شهادة الشاشة، جرّب تاني")
            return
        }

        var h = SHA256()
        h.update(data: client.0)
        h.update(data: client.1)
        h.update(data: server.0)
        h.update(data: server.1)
        h.update(data: codeBytes.subdata(in: 1..<3))
        let digest = Data(h.finalize())

        guard digest[0] == codeBytes[0] else {
            onCodeRejected?("الكود مش مظبوط، راجعه على الشاشة واكتبه تاني")
            return
        }
        send { w in
            w.message(40) { s in s.bytes(1, digest) }
        }
    }

    private func send(_ build: (inout ProtoWriter) -> Void) {
        var w = ProtoWriter()
        w.int(1, 2)      // protocol_version
        w.int(2, 200)    // status OK
        build(&w)
        conn.send(w.data)
    }

    private func handle(_ d: Data) {
        guard !done, let m = ProtoMessage.parse(d) else { return }
        let status = m.int(2) ?? 0
        guard status == 200 else {
            if status == 402 {
                onCodeRejected?("الكود غلط، جرّب تاني")
                return
            }
            done = true
            conn.cancel()
            onFailed?("الشاشة رفضت الاقتران (كود \(status)). جرّب تاني.")
            return
        }

        if m.has(11) {            // PairingRequestAck -> send options
            send { w in
                w.message(20) { o in
                    o.message(1) { e in e.int(1, 3); e.int(2, 6) }   // HEXADECIMAL, 6 symbols
                    o.int(3, 1)                                       // ROLE_TYPE_INPUT
                }
            }
        } else if m.has(20) {     // PairingOption -> send configuration
            send { w in
                w.message(30) { c in
                    c.message(1) { e in e.int(1, 3); e.int(2, 6) }
                    c.int(2, 1)
                }
            }
        } else if m.has(31) {     // ConfigurationAck -> TV is now showing the code
            onNeedCode?()
        } else if m.has(41) {     // SecretAck -> paired
            done = true
            conn.cancel()
            onSuccess?()
        }
    }
}
