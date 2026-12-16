import Foundation

/// Minimal protobuf writer (enough for the Android TV Remote v2 protocol).
struct ProtoWriter {
    private(set) var data = Data()

    mutating func varint(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }

    mutating func tag(_ field: Int, _ wire: Int) {
        varint(UInt64((field << 3) | wire))
    }

    mutating func int(_ field: Int, _ value: Int) {
        tag(field, 0)
        varint(UInt64(bitPattern: Int64(value)))
    }

    mutating func bytes(_ field: Int, _ value: Data) {
        tag(field, 2)
        varint(UInt64(value.count))
        data.append(value)
    }

    mutating func string(_ field: Int, _ value: String) {
        bytes(field, Data(value.utf8))
    }

    mutating func message(_ field: Int, _ build: (inout ProtoWriter) -> Void) {
        var inner = ProtoWriter()
        build(&inner)
        bytes(field, inner.data)
    }

    static func build(_ f: (inout ProtoWriter) -> Void) -> Data {
        var w = ProtoWriter()
        f(&w)
        return w.data
    }
}

/// Minimal protobuf reader: keeps varints and length-delimited fields by field number.
struct ProtoMessage {
    private(set) var varints: [Int: UInt64] = [:]
    private(set) var blobs: [Int: [Data]] = [:]

    static func parse(_ data: Data) -> ProtoMessage? {
        let b = [UInt8](data)
        var i = 0
        var m = ProtoMessage()

        func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while i < b.count {
                let byte = b[i]
                i += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
                if shift > 63 { return nil }
            }
            return nil
        }

        while i < b.count {
            guard let key = readVarint() else { return nil }
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            switch wire {
            case 0:
                guard let v = readVarint() else { return nil }
                m.varints[field] = v
            case 1:
                i += 8
            case 2:
                guard let l = readVarint(), l < 10_000_000 else { return nil }
                let len = Int(l)
                guard i + len <= b.count else { return nil }
                m.blobs[field, default: []].append(Data(b[i..<(i + len)]))
                i += len
            case 5:
                i += 4
            default:
                return nil
            }
        }
        return m
    }

    func has(_ f: Int) -> Bool { varints[f] != nil || blobs[f] != nil }
    func int(_ f: Int) -> Int? { varints[f].map { Int(truncatingIfNeeded: $0) } }
    func data(_ f: Int) -> Data? { blobs[f]?.first }
    func msg(_ f: Int) -> ProtoMessage? { data(f).flatMap { ProtoMessage.parse($0) } }
    func string(_ f: Int) -> String? { data(f).flatMap { String(data: $0, encoding: .utf8) } }
}

extension Data {
    init?(hex: String) {
        var d = Data()
        var it = hex.makeIterator()
        while let a = it.next() {
            guard let b = it.next(), let v = UInt8(String([a, b]), radix: 16) else { return nil }
            d.append(v)
        }
        self = d
    }
}
