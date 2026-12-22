import Foundation
import CoreMotion
import SleepOnsetCore

/// Sensor reads are independent of alarm scheduling. Never read on the alarm timer.
actor MotionArchive {
    static let shared = MotionArchive()
    private let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wrist", isDirectory: true)

    private func folder(_ start: Date) -> URL {
        root.appendingPathComponent(String(Int(start.timeIntervalSince1970)), isDirectory: true)
    }

    func remove(_ start: Date) {
        try? FileManager.default.removeItem(at: folder(start))
    }

    func prune() {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-7*86400).timeIntervalSince1970
        for url in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            if let stamp = Double(url.lastPathComponent), stamp < cutoff { try? fm.removeItem(at: url) }
        }
    }

    struct Progress: Codable {
        var seconds = 0
        var samples = 0
        var empty = 0
    }

    func collect(start: Date, end: Date, budget: Double) throws -> Progress {
        let now = Date()
        let limit = Int(min(end, now.addingTimeInterval(-240)).timeIntervalSince(start))
        guard limit > 0, now.timeIntervalSince(start) < 72*3600 else { return Progress() }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        let fm = FileManager.default
        let dir = folder(start)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var excluded = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try excluded.setResourceValues(flags)
        let index = dir.appendingPathComponent("index.json")
        var state = fm.fileExists(atPath: index.path)
            ? try JSONDecoder().decode(Progress.self, from: Data(contentsOf: index)) : Progress()
        let recorder = CMSensorRecorder()
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        while state.seconds < limit && ProcessInfo.processInfo.systemUptime < deadline {
            let lower = state.seconds
            let upper = min(limit, lower + 300)
            if upper-lower < 300 && end > now.addingTimeInterval(-240) { break }
            let from = start.addingTimeInterval(Double(lower))
            let to = start.addingTimeInterval(Double(upper))
            var block = MotionBlock()
            if let list = recorder.accelerometerData(from: from, to: to) {
                for case let sample as CMRecordedAccelerometerData in list {
                    guard sample.startDate >= from, sample.startDate < to else { continue }
                    let a = sample.acceleration
                    block.append(seconds: sample.startDate.timeIntervalSince(start), x:a.x, y:a.y, z:a.z)
                }
            }
            // Never treat a missing block as stillness.
            if block.data.isEmpty {
                if now.timeIntervalSince(to) < 15*60 { break }
                state.empty += 1
            }
            try block.data.write(to: dir.appendingPathComponent("\(lower).bin"), options: options)
            state.seconds = upper
            state.samples += block.data.count / 20
            try JSONEncoder().encode(state).write(to: index, options: options)
        }
        return state
    }
}
