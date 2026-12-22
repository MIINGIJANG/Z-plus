import Foundation

public struct SleepSpan {
    public let start: Date
    public let end: Date
    public init(_ start: Date, _ end: Date) { self.start = start; self.end = end }
}

public enum Personalization {
    // Never learn from a fragment before bedtime, or count overlapping samples twice.
    public static func firstSleep(_ spans: [SleepSpan], start: Date, end: Date) -> Date? {
        let ordered = spans.filter { $0.end > start && $0.start < end && $0.end > $0.start }
            .sorted { $0.start < $1.start }
        guard let first = ordered.first, first.start >= start else { return nil }
        var cursor = start
        var total = 0.0
        for span in ordered {
            if cursor != start && span.start.timeIntervalSince(cursor) > 90 * 60 { break }
            let stop = min(end, span.end)
            total += max(0, stop.timeIntervalSince(max(cursor, span.start)))
            cursor = max(cursor, stop)
        }
        return total >= 30 * 60 ? first.start : nil
    }

    public struct Pair: Equatable {
        public let start: Date
        public let raw: Date
        public let reference: Date
        public var residual: Double { reference.timeIntervalSince(raw) }

        public init?(start: Date, end: Date, raw: Date?, reference: Date?,
                     valid: Int, count: Int, duration: TimeInterval) {
            guard duration >= 3600, let raw, let reference, count >= 16,
                  valid * 10 >= count * 9, start <= min(raw, reference),
                  max(raw, reference) < end, max(raw, reference).timeIntervalSince(start) <= 3*3600,
                  abs(reference.timeIntervalSince(raw)) <= 30*60 else { return nil }
            self.start = start
            self.raw = raw
            self.reference = reference
        }
    }

    public struct Profile {
        public let pairs: [Pair]
        public let offset: TimeInterval
        public let rawMAE: Double?
        public let trialMAE: Double?
        public var latencies: [Double] { pairs.suffix(14).map { $0.reference.timeIntervalSince($0.start) } }

        public init(_ observations: [Pair]) {
            var unique = [Date: Pair]()
            for p in observations { unique[p.start] = p }
            let all = Array(unique.values.sorted { $0.start < $1.start }.suffix(21))
            pairs = all
            // For each validation night use only labels from earlier nights.
            var baseline = 0.0, trial = 0.0, hits = 0, better = 0, n = 0
            for i in all.indices where i >= 5 && i >= all.count - 7 {
                let p = all[i]
                let proposed = Self.estimate(Array(all.prefix(i)))
                let shifted = max(p.start, p.raw.addingTimeInterval(proposed))
                let a = abs(p.residual), b = abs(shifted.timeIntervalSince(p.reference))
                baseline += a
                trial += b
                hits += (b <= 1200 ? 1 : 0) - (a <= 1200 ? 1 : 0)
                if b < a { better += 1 }
                n += 1
            }
            rawMAE = n == 0 ? nil : baseline / Double(n)
            trialMAE = n == 0 ? nil : trial / Double(n)
            let approved = n >= 4 && baseline - trial >= Double(n) * 60 && hits >= 0 && better*2 > n
            offset = approved ? Self.estimate(all) : 0
        }

        private static func estimate(_ pairs: [Pair]) -> Double {
            let values = pairs.suffix(14).map(\.residual).sorted()
            guard values.count >= 5 else { return 0 }
            let median = (values[(values.count - 1)/2] + values[values.count/2])/2
            return max(-600, min(600, median))
        }
    }

    public static func adjusted(raw: Date?, start: Date, observedUntil: Date?, offset: Double) -> Date? {
        guard let raw else { return nil }
        return max(start, min(observedUntil ?? raw, raw.addingTimeInterval(max(-600,min(offset,600)))))
    }
}
