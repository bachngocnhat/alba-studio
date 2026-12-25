import Foundation

public struct PTPResponse: Sendable {
    public var code: UInt16
    public var data: Data
    public init(code: UInt16, data: Data) {
        self.code = code
        self.data = data
    }
}

public protocol PTPTransport: AnyObject {
    func transact(_ operation: UInt16, _ parameters: [UInt32], out: Data?) async throws -> PTPResponse
}

public enum PTPError: LocalizedError {
    case code(UInt16, UInt16), malformed, busy
    public var errorDescription: String? {
        switch self {
        case let .code(op, rc): return String(format: tr("Máy ảnh từ chối lệnh 0x%04X (mã 0x%04X)", "The camera refused command 0x%04X (code 0x%04X)"), op, rc)
        case .malformed: return tr("Dữ liệu từ máy ảnh không đúng định dạng", "The camera sent data in an unexpected format")
        case .busy: return tr("Máy ảnh đang bận", "The camera is busy")
        }
    }
}

public struct ByteReader {
    let bytes: [UInt8]
    public var offset = 0
    public init(_ data: Data) { bytes = [UInt8](data) }
    public var remaining: Int { bytes.count - offset }

    public mutating func integer(_ size: Int) -> UInt64? {
        guard size >= 0, remaining >= size else { return nil }
        var v: UInt64 = 0
        for i in 0..<min(size, 8) { v |= UInt64(bytes[offset + i]) << (8 * UInt64(i)) }
        offset += size
        return v
    }
    public mutating func u8() -> UInt8? { integer(1).map { UInt8($0) } }
    public mutating func u16() -> UInt16? { integer(2).map { UInt16($0) } }
    public mutating func u32() -> UInt32? { integer(4).map { UInt32($0) } }
    public func peekU16() -> UInt16? {
        remaining >= 2 ? UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 : nil
    }
    public mutating func string() -> String? {
        guard let n = u8() else { return nil }
        var units: [UInt16] = []
        for _ in 0..<Int(n) {
            guard let c = u16() else { return nil }
            if c != 0 { units.append(c) }
        }
        return String(decoding: units, as: UTF16.self)
    }
    public mutating func u16Array() -> [UInt16]? {
        guard let n = u32(), Int(n) * 2 <= remaining else { return nil }
        return (0..<Int(n)).compactMap { _ in u16() }
    }
}

public enum PTPWire {
    public static func command(_ operation: UInt16, _ transaction: UInt32, _ parameters: [UInt32]) -> Data {
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(UInt32(12 + parameters.count * 4))
        put(UInt16(1))
        put(operation)
        put(transaction)
        parameters.forEach { put($0) }
        return d
    }

    static func container(_ d: Data) -> (length: Int, type: UInt16, code: UInt16)? {
        var r = ByteReader(d.prefix(12))
        guard d.count >= 12, let l = r.u32(), let t = r.u16(), let c = r.u16() else { return nil }
        return (Int(l), t, c)
    }

    public static func decode(_ first: Data, _ second: Data, operation: UInt16) -> PTPResponse? {
        func isResponse(_ d: Data) -> Bool {
            guard let c = container(d) else { return false }
            return c.type == 3 && c.length == d.count && d.count <= 32
        }
        let response: Data, payload: Data
        if isResponse(second) { response = second; payload = first } else if isResponse(first) { response = first; payload = second } else { return nil }
        var body = payload
        if let c = container(payload), c.type == 2, c.code == operation, c.length == payload.count { body = payload.dropFirst(12) }
        return PTPResponse(code: container(response)!.code, data: Data(body))
    }

    public static func event(_ d: Data) -> (code: UInt16, parameter: UInt32?)? {
        guard let c = container(d), c.type == 4 else { return nil }
        var r = ByteReader(d)
        r.offset = 12
        return (c.code, r.u32())
    }
}

public struct PTPDeviceInfo: Equatable, Sendable {
    public var manufacturer = ""
    public var model = ""
    public var version = ""
    public var serial = ""
    public var operations: [UInt16] = []

    public init?(_ data: Data) {
        var r = ByteReader(data)
        guard r.u16() != nil, r.u32() != nil, r.u16() != nil, r.string() != nil, r.u16() != nil,
              let ops = r.u16Array(), r.u16Array() != nil, r.u16Array() != nil, r.u16Array() != nil, r.u16Array() != nil,
              let man = r.string(), let mod = r.string() else { return nil }
        operations = ops
        manufacturer = man
        model = mod
        version = r.string() ?? ""
        serial = r.string() ?? ""
    }
}

public struct PTPObjectInfo: Equatable, Sendable {
    public var format: UInt16
    public var size: UInt32
    public var name: String

    public init?(_ data: Data) {
        var r = ByteReader(data)
        guard r.u32() != nil, let f = r.u16(), r.u16() != nil, let s = r.u32() else { return nil }
        format = f
        size = s
        guard data.count > 52 else { name = ""; return }
        r.offset = 52
        name = r.string() ?? ""
    }
}

public enum SonyProperties {
    static func size(_ type: UInt16) -> Int? {
        switch type {
        case 1, 2: return 1
        case 3, 4: return 2
        case 5, 6: return 4
        case 7, 8: return 8
        case 9, 10: return 16
        default: return nil
        }
    }

    static func value(_ r: inout ByteReader, _ type: UInt16) -> Int64?? {
        if type == 0xFFFF { return r.string() == nil ? Optional<Int64?>.none : .some(nil) }
        if type & 0x4000 != 0 {
            guard let n = r.u32(), let s = size(type & ~0x4000), Int(n) * s <= r.remaining else { return .none }
            r.offset += Int(n) * s
            return .some(nil)
        }
        guard let s = size(type), let raw = r.integer(s) else { return .none }
        switch type {
        case 1: return Int64(Int8(truncatingIfNeeded: raw))
        case 3: return Int64(Int16(truncatingIfNeeded: raw))
        case 5: return Int64(Int32(truncatingIfNeeded: raw))
        default: return Int64(truncatingIfNeeded: raw)
        }
    }

    public static func parse(_ data: Data) -> [UInt16: Int64] {
        var out: [UInt16: Int64] = [:]
        guard data.count > 8 else { return out }
        var r = ByteReader(data)
        r.offset = 8
        while r.remaining >= 6 {
            guard let code = r.u16(), let type = r.u16(), r.u8() != nil, r.u8() != nil,
                  value(&r, type) != nil, let current = value(&r, type) else { break }
            if let v = current { out[code] = v }
            guard let form = r.u8() else { break }
            var ok = true
            if form == 1 {
                for _ in 0..<3 where ok { ok = value(&r, type) != nil }
            } else if form == 2 {
                ok = list(&r, type)
                if ok, let next = r.peekU16(), next < 0x200 { ok = list(&r, type) }
            }
            if !ok { break }
        }
        return out
    }

    private static func list(_ r: inout ByteReader, _ type: UInt16) -> Bool {
        guard let n = r.u16() else { return false }
        for _ in 0..<Int(n) where value(&r, type) == nil { return false }
        return true
    }
}

public struct CameraStatus: Equatable, Sendable {
    public var model = ""
    public var maker = ""
    public var serial = ""
    public var firmware = ""
    public var battery: Int?
    public var remainingShots: Int?
    public var iso: String?
    public var shutter: String?
    public var aperture: String?
    public var compensation: String?
    public init() {}

    public mutating func update(sony p: [UInt16: Int64]) {
        if let v = p[0xD218], (0...100).contains(v) { battery = Int(v) }
        if let v = p[0xD249], v >= 0 { remainingShots = Int(v) }
        if let v = p[0xD21E] {
            let base = v & 0xFFFFFF
            iso = base == 0xFFFFFF ? tr("Tự động", "Auto") : "\(base)"
        }
        if let v = p[0xD20D] {
            let n = v >> 16 & 0xFFFF, d = v & 0xFFFF
            if v == 0 { shutter = "Bulb" } else if d > 0 {
                shutter = n == 1 || Double(n) / Double(d) < 0.3 ? "1/\(Int((Double(d) / Double(max(n, 1))).rounded()))" : String(format: "%gs", Double(n) / Double(d))
            }
        }
        if let v = p[0x5007], v > 0, v < 0xFFFF { aperture = String(format: "f/%g", Double(v) / 100) }
        if let v = p[0x5010] { compensation = String(format: "%+.1f EV", Double(v) / 1000) }
    }
}

public struct CapturedFile: Sendable {
    public var name: String
    public var data: Data
}

public actor SonyRemote {
    public static let connectOperation: UInt16 = 0x9201
    static let captured: UInt32 = 0xFFFF_C001
    let transport: PTPTransport
    public private(set) var status = CameraStatus()
    private var busy = false
    private var connectedAt = Date.distantPast
    private var counter = 0
    private let warmup: TimeInterval

    public init(transport: PTPTransport, info: PTPDeviceInfo, warmup: TimeInterval = 3) {
        self.transport = transport
        self.warmup = warmup
        status.model = info.model
        status.maker = info.manufacturer
        status.serial = info.serial
        status.firmware = info.version
    }

    @discardableResult
    private func call(_ op: UInt16, _ p: [UInt32] = [], out: Data? = nil) async throws -> Data {
        let r = try await transport.transact(op, p, out: out)
        guard r.code == 0x2001 else { throw PTPError.code(op, r.code) }
        return r.data
    }

    public func connect() async throws {
        try await call(0x9201, [1, 0, 0])
        try await call(0x9201, [2, 0, 0])
        for _ in 0..<20 {
            if try await call(0x9202, [0x12C, 1]).count > 2 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await call(0x9201, [3, 0, 0])
        connectedAt = Date()
    }

    private func properties() async throws -> [UInt16: Int64] {
        let p = SonyProperties.parse(try await call(0x9209))
        status.update(sony: p)
        return p
    }

    public func poll() async throws -> [CapturedFile] {
        guard !busy else { return [] }
        busy = true
        defer { busy = false }
        return try await collect()
    }

    private func collect() async throws -> [CapturedFile] {
        var files: [CapturedFile] = []
        for _ in 0..<50 {
            guard let pending = try await properties()[0xD215], pending & 0xFFFF >= 0x8000 else { break }
            guard let info = PTPObjectInfo(try await call(0x1008, [Self.captured])) else { throw PTPError.malformed }
            let data = try await call(0x1009, [Self.captured])
            guard !data.isEmpty, info.size == 0 || info.size == .max || data.count == Int(info.size) else { throw PTPError.malformed }
            counter += 1
            let fallback = String(format: "SONY%05d.%@", counter, info.format == 0xB101 ? "ARW" : "JPG")
            files.append(CapturedFile(name: info.name.isEmpty ? fallback : info.name, data: data))
        }
        return files
    }

    private func control(_ property: UInt32, _ value: UInt16) async throws {
        try await call(0x9207, [property], out: withUnsafeBytes(of: value.littleEndian) { Data($0) })
    }

    public func shoot() async throws {
        for _ in 0..<100 where busy { try await Task.sleep(nanoseconds: 50_000_000) }
        guard !busy else { throw PTPError.busy }
        busy = true
        defer { busy = false }
        let wait = warmup - Date().timeIntervalSince(connectedAt)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        do {
            try await control(0xD2C1, 2)
            try await control(0xD2C2, 2)
            let start = Date()
            while Date().timeIntervalSince(start) < 1 {
                if let f = try await properties()[0xD213], f == 2 || f == 3 { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        } catch {
            try? await control(0xD2C2, 1)
            try? await control(0xD2C1, 1)
            throw error
        }
        try await control(0xD2C2, 1)
        try await control(0xD2C1, 1)
    }
}
