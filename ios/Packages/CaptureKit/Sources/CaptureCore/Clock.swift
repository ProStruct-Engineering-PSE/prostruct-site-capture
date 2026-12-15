import Foundation

/// Where "now" comes from. Injected so retry timing and timestamps are testable.
public protocol ClockSource: Sendable {
    func now() -> Date
}

public struct SystemClock: ClockSource {
    public init() {}
    public func now() -> Date { Date() }
}

/// Random numbers in 0..<1 for retry jitter. Injected so tests are repeatable.
public protocol RandomSource: Sendable {
    func nextUnit() -> Double
}

public struct SystemRandom: RandomSource {
    public init() {}
    public func nextUnit() -> Double { Double.random(in: 0..<1) }
}

/// Retry delays: 5 s, 15 s, 45 s, ... (x3 each time) up to 30 minutes, with +/-20% jitter so many iPads don't retry
/// in step. The cap holds after jitter.
public struct Backoff: Sendable, Equatable {
    public var base: TimeInterval
    public var factor: Double
    public var cap: TimeInterval
    public var jitter: Double
    public init(base: TimeInterval = 5, factor: Double = 3, cap: TimeInterval = 30 * 60, jitter: Double = 0.2) {
        self.base = base; self.factor = factor; self.cap = cap; self.jitter = jitter
    }

    /// Delay before retry number `attempt` (1 = first retry). `unit` is a random number in 0..<1.
    public func delay(attempt: Int, unit: Double) -> TimeInterval {
        let n = max(1, attempt)
        let raw = min(cap, base * pow(factor, Double(n - 1)))
        let jittered = raw * (1 - jitter + 2 * jitter * unit)
        return min(cap, max(0, jittered))
    }
}
