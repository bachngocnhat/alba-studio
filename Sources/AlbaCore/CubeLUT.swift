import Foundation

public struct CubeLUT: Equatable, Sendable {
    public let size: Int
    public let table: [SIMD3<Float>]
    let low: SIMD3<Float>
    let high: SIMD3<Float>

    public enum ParseError: LocalizedError {
        case unsupported, malformed
        public var errorDescription: String? {
            switch self {
            case .unsupported: return tr("Chỉ hỗ trợ LUT 3D trong file .cube", "Only 3D LUTs in .cube files are supported")
            case .malformed: return tr("File .cube bị lỗi hoặc thiếu dữ liệu", "The .cube file is damaged or incomplete")
            }
        }
    }

    public init(text: String) throws {
        var size = 0
        var rows: [SIMD3<Float>] = []
        var low = SIMD3<Float>(repeating: 0)
        var high = SIMD3<Float>(repeating: 1)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts[0] == "LUT_1D_SIZE" { throw ParseError.unsupported }
            if parts[0] == "LUT_3D_SIZE" {
                size = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                guard (2...129).contains(size) else { throw ParseError.malformed }
                rows.reserveCapacity(size * size * size)
                continue
            }
            let values = parts.compactMap { Float($0) }
            if parts[0] == "DOMAIN_MIN", values.count == 3 { low = SIMD3(values[0], values[1], values[2]); continue }
            if parts[0] == "DOMAIN_MAX", values.count == 3 { high = SIMD3(values[0], values[1], values[2]); continue }
            if values.count == 3 && parts.count == 3 { rows.append(SIMD3(values[0], values[1], values[2])) }
        }
        guard size > 1, rows.count == size * size * size,
              high.x > low.x, high.y > low.y, high.z > low.z else { throw ParseError.malformed }
        self.size = size
        self.table = rows
        self.low = low
        self.high = high
    }

    public func sample(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let n = Float(size - 1)
        let p = (((c - low) / (high - low)).clamped(lowerBound: .zero, upperBound: .one)) * n
        let f = p.rounded(.down)
        let t = p - f
        let x0 = Int(f.x), y0 = Int(f.y), z0 = Int(f.z)
        let x1 = min(x0 + 1, size - 1), y1 = min(y0 + 1, size - 1), z1 = min(z0 + 1, size - 1)
        func at(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { table[x + y * size + z * size * size] }
        let c00 = at(x0, y0, z0) * (1 - t.x) + at(x1, y0, z0) * t.x
        let c10 = at(x0, y1, z0) * (1 - t.x) + at(x1, y1, z0) * t.x
        let c01 = at(x0, y0, z1) * (1 - t.x) + at(x1, y0, z1) * t.x
        let c11 = at(x0, y1, z1) * (1 - t.x) + at(x1, y1, z1) * t.x
        return (c00 * (1 - t.y) + c10 * t.y) * (1 - t.z) + (c01 * (1 - t.y) + c11 * t.y) * t.z
    }
}
