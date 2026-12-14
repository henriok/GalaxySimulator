import Foundation

/// Bump when the generator changes in a way that alters existing systems.
public let systemForgeVersion: UInt64 = 1

/// FNV-1a 64-bit hash: stable across machines, launches and Swift versions.
public func fnv1a(_ text: String) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return hash
}

/// Seed for a star's system: hash of the stable catalog id plus the generator version.
public func systemSeed(starId: String, version: UInt64 = systemForgeVersion) -> UInt64 {
    fnv1a("\(starId)#v\(version)")
}

/// SplitMix64: small, fast, deterministic.
public struct SplitMix64: Sendable {
    private var state: UInt64
    public init(_ seed: UInt64) { state = seed }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    public mutating func next() -> Double { Double(nextUInt64() >> 11) / Double(1 << 53) }
    public mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
    public mutating func chance(_ p: Double) -> Bool { next() < p }
    /// Log-uniform in [low, high].
    public mutating func logRange(_ low: Double, _ high: Double) -> Double { exp(range(log(low), log(high))) }
    /// Approximately normal (sum of uniforms).
    public mutating func normal(_ mean: Double = 0, _ sd: Double = 1) -> Double {
        var s = 0.0
        for _ in 0..<6 { s += next() }
        return mean + (s - 3) * sd / 0.7071
    }
    /// Independent child stream, e.g. one per planet.
    public func child(_ index: Int) -> SplitMix64 {
        var copy = self
        return SplitMix64(copy.nextUInt64() ^ (UInt64(index) &* 0xD6E8_FEB8_6659_FD93))
    }
}
