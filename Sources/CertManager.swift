import Foundation
import Security

struct RemoteError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Tiny DER builder for a self-signed X.509 (v1) certificate.
enum DER {
    static func length(_ n: Int) -> Data {
        if n < 128 { return Data([UInt8(n)]) }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xFF), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        var d = Data([tag])
        d.append(length(content.count))
        d.append(content)
        return d
    }
    static func seq(_ parts: [Data]) -> Data { tlv(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: [Data]) -> Data { tlv(0x31, parts.reduce(Data(), +)) }
    static func oid(_ bytes: [UInt8]) -> Data { tlv(0x06, Data(bytes)) }
    static func utf8(_ s: String) -> Data { tlv(0x0C, Data(s.utf8)) }
    static func utcTime(_ s: String) -> Data { tlv(0x17, Data(s.utf8)) }
    static func bitString(_ d: Data) -> Data { tlv(0x03, Data([0x00]) + d) }
    static let null = Data([0x05, 0x00])
}

struct DERReader {
    let b: [UInt8]
    var i = 0
    init(_ b: [UInt8]) { self.b = b }

    mutating func header(_ tag: UInt8) -> Int? {
        guard i < b.count, b[i] == tag else { return nil }
        i += 1
        guard i < b.count else { return nil }
        var len = Int(b[i]); i += 1
        if len & 0x80 != 0 {
            let n = len & 0x7F
            len = 0
            for _ in 0..<n {
                guard i < b.count else { return nil }
                len = (len << 8) | Int(b[i]); i += 1
            }
        }
        return len
    }
    mutating func enter(_ tag: UInt8) -> Bool { header(tag) != nil }
    mutating func read(_ tag: UInt8) -> [UInt8]? {
        guard let l = header(tag), i + l <= b.count else { return nil }
        defer { i += l }
        return Array(b[i..<(i + l)])
    }
}

enum RSAKeyParts {
    /// Returns (modulus, exponent) without leading zero bytes.
    static func get(_ key: SecKey) -> (Data, Data)? {
        guard let ext = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        var r = DERReader([UInt8](ext))
        guard r.enter(0x30), let n = r.read(0x02), let e = r.read(0x02) else { return nil }
        return (Data(n.drop(while: { $0 == 0 })), Data(e.drop(while: { $0 == 0 })))
    }
}

/// Creates and stores the client certificate the TV uses to recognise this phone.
final class CertManager {
    static let shared = CertManager()

    private let keyTag = "com.yousef.grouhyremote.clientkey".data(using: .utf8)!
    private let certLabel = "GrouhyRemoteClientCert"
    private let certDefaultsKey = "clientCertDER"

    func identity() throws -> SecIdentity {
        if let id = findIdentity() { return id }
        reset()
        try create()
        guard let id = findIdentity() else { throw RemoteError(message: "مقدرتش أجهّز شهادة الاتصال") }
        return id
    }

    func reset() {
        SecItemDelete([kSecClass as String: kSecClassKey,
                       kSecAttrApplicationTag as String: keyTag] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassCertificate,
                       kSecAttrLabel as String: certLabel] as CFDictionary)
        UserDefaults.standard.removeObject(forKey: certDefaultsKey)
    }

    private func findIdentity() -> SecIdentity? {
        guard let saved = UserDefaults.standard.data(forKey: certDefaultsKey) else { return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassIdentity,
                                kSecReturnRef as String: true,
                                kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let items = out as? [Any] else { return nil }
        for item in items {
            let id = item as! SecIdentity
            var cert: SecCertificate?
            if SecIdentityCopyCertificate(id, &cert) == errSecSuccess, let cert,
               (SecCertificateCopyData(cert) as Data) == saved {
                return id
            }
        }
        return nil
    }

    private func create() throws {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: keyTag
            ]
        ]
        var err: Unmanaged<CFError>?
        guard let priv = SecKeyCreateRandomKey(attrs as CFDictionary, &err),
              let pub = SecKeyCopyPublicKey(priv),
              let pubDER = SecKeyCopyExternalRepresentation(pub, &err) as Data? else {
            throw RemoteError(message: "فشل إنشاء المفتاح")
        }
        let der = try makeCertificate(privateKey: priv, pkcs1PublicKey: pubDER)
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else {
            throw RemoteError(message: "فشل إنشاء الشهادة")
        }
        let add: [String: Any] = [kSecClass as String: kSecClassCertificate,
                                  kSecValueRef as String: cert,
                                  kSecAttrLabel as String: certLabel]
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess || st == errSecDuplicateItem else {
            throw RemoteError(message: "Keychain error \(st)")
        }
        UserDefaults.standard.set(der, forKey: certDefaultsKey)
    }

    private func makeCertificate(privateKey: SecKey, pkcs1PublicKey: Data) throws -> Data {
        let sha256WithRSA = DER.seq([DER.oid([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]), DER.null])
        let rsaEncryption = DER.seq([DER.oid([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]), DER.null])
        let name = DER.seq([DER.set([DER.seq([DER.oid([0x55, 0x04, 0x03]), DER.utf8("atvremote")])])])

        var serial = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial)
        serial[0] = (serial[0] & 0x7F) | 0x01

        let tbs = DER.seq([
            DER.tlv(0x02, Data(serial)),
            sha256WithRSA,
            name,
            DER.seq([DER.utcTime("250101000000Z"), DER.utcTime("450101000000Z")]),
            name,
            DER.seq([rsaEncryption, DER.bitString(pkcs1PublicKey)])
        ])

        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256,
                                              tbs as CFData, &err) as Data? else {
            throw RemoteError(message: "فشل توقيع الشهادة")
        }
        return DER.seq([tbs, sha256WithRSA, DER.bitString(sig)])
    }
}
