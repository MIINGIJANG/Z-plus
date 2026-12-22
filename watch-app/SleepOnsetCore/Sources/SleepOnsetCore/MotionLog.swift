import Foundation

// One 20-byte record per sample. Seconds since the start (Float64), x/y/z in g
// (Float32), all little-endian. Blocks are replaced atomically after interruptions.
public struct MotionBlock {
    public private(set) var data = Data()
    public private(set) var last = -1.0
    public init() {}
    public mutating func append(seconds: Double, x: Double, y: Double, z: Double) {
        guard seconds.isFinite, seconds >= 0, seconds > last,
              x.isFinite, y.isFinite, z.isFinite else { return }
        last = seconds
        var stamp = seconds.bitPattern.littleEndian
        withUnsafeBytes(of: &stamp) { data.append(contentsOf: $0) }
        for v in [x,y,z] {
            var bits = Float(v).bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
    }
}
