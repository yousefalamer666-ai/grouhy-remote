import Foundation
import Network
import Security

final class CertBox { var cert: SecCertificate? }

/// TLS connection to the TV that sends/receives varint-length-prefixed protobuf messages.
final class FramedConnection {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private let certBox: CertBox
    private var buffer = Data()
    private var closed = false

    var onReady: (() -> Void)?
    var onMessage: ((Data) -> Void)?
    var onClosed: ((Error?) -> Void)?
    var serverCertificate: SecCertificate? { certBox.cert }

    init(host: String, port: UInt16, identity: SecIdentity) {
        let q = DispatchQueue(label: "grouhy.connection")
        let box = CertBox()

        let tls = NWProtocolTLS.Options()
        let sp = tls.securityProtocolOptions
        if let sid = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(sp, sid)
        }
        sec_protocol_options_set_min_tls_protocol_version(sp, .TLSv12)
        // The TV uses a self-signed certificate: accept it and keep it (needed for pairing).
        sec_protocol_options_set_verify_block(sp, { _, trust, complete in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            if let chain = SecTrustCopyCertificateChain(t) as? [SecCertificate] {
                box.cert = chain.first
            }
            complete(true)
        }, q)

        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 8
        tcp.enableKeepalive = true
        let params = NWParameters(tls: tls, tcp: tcp)

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host),
                                           port: NWEndpoint.Port(rawValue: port)!)
        conn = NWConnection(to: endpoint, using: params)
        queue = q
        certBox = box
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                DispatchQueue.main.async { self.onReady?() }
                self.receive()
            case .failed(let e):
                self.finish(e)
            case .waiting(let e):
                self.finish(e)
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    func cancel() {
        closed = true
        conn.cancel()
    }

    func send(_ payload: Data) {
        var frame = Data()
        var n = UInt64(payload.count)
        while n >= 0x80 {
            frame.append(UInt8(n & 0x7F) | 0x80)
            n >>= 7
        }
        frame.append(UInt8(n))
        frame.append(payload)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func finish(_ error: Error?) {
        guard !closed else { return }
        closed = true
        conn.cancel()
        DispatchQueue.main.async { self.onClosed?(error) }
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.drain()
            }
            if isComplete || error != nil {
                self.finish(error)
                return
            }
            self.receive()
        }
    }

    private func drain() {
        while true {
            let b = [UInt8](buffer)
            var len = 0, shift = 0, idx = 0
            var ok = false
            while idx < b.count {
                let byte = b[idx]; idx += 1
                len |= Int(byte & 0x7F) << shift
                if byte & 0x80 == 0 { ok = true; break }
                shift += 7
                if shift > 28 { return }
            }
            guard ok, b.count - idx >= len else { return }
            let msg = Data(b[idx..<(idx + len)])
            buffer = Data(b[(idx + len)...])
            DispatchQueue.main.async { self.onMessage?(msg) }
        }
    }
}
