/// やり取りの中の出来事を、単調増加の時計で記録する（設計書 第 3 節）。
public struct Timeline: Sendable {
    public struct Mark: Sendable {
        public let name: String
        public let instant: ContinuousClock.Instant
    }

    public private(set) var marks: [Mark] = []
    private let clock = ContinuousClock()

    public init() {}

    /// 現在時刻で出来事を記録する。
    public mutating func mark(_ name: String) {
        marks.append(Mark(name: name, instant: clock.now))
    }

    /// 2 つの出来事の間隔。どちらかが記録されていなければ nil。
    public func interval(from start: String, to end: String) -> Duration? {
        guard let s = marks.last(where: { $0.name == start }),
              let e = marks.last(where: { $0.name == end }) else { return nil }
        return e.instant - s.instant
    }
}

extension Duration {
    /// ミリ秒（小数）。
    public var milliseconds: Double {
        let c = components
        return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
    }
}
