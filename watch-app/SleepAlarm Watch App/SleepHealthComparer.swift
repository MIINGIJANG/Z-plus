import Foundation
import HealthKit
import SleepOnsetCore
import WatchKit

@MainActor
final class SleepHealthComparer {
    static let shared = SleepHealthComparer()
    private let health = HKHealthStore()
    private let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!
    private var observer: HKObserverQuery?
    private var syncing: Task<Void, Never>?
    private var again = false
    private let enabledKey = "sleepReadRequested"
    var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    // Request only on a user action in the foreground. Authorization completion
    // does not establish whether HealthKit actually granted read access.
    func connect() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            NightStore.shared.healthStatus = "건강 앱을 사용할 수 없어요"
            return
        }
        do {
            try await health.requestAuthorization(toShare: [], read: [type])
            UserDefaults.standard.set(true, forKey: enabledKey)
            NightStore.shared.healthStatus = "건강 앱 연결 요청 완료 · 수면 기록 대기"
            observe()
            await sync()
        } catch {
            NightStore.shared.healthStatus = "건강 앱 권한 요청을 완료하지 못했어요"
        }
    }

    func observe() {
        guard enabled, observer == nil, HKHealthStore.isHealthDataAvailable() else { return }
        let query = HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
            Task { @MainActor in
                defer { done() }
                guard error == nil else { return }
                await SleepHealthComparer.shared.sync()
            }
        }
        observer = query
        health.execute(query)
        health.enableBackgroundDelivery(for: type, frequency: .hourly) { success, _ in
            if !success {
                Task { @MainActor in NightStore.shared.deliveryWarning = true }
            }
        }
    }

    func sync() async {
        guard enabled else { return }
        if let syncing {
            again = true
            await syncing.value
            return
        }
        let task = Task { @MainActor in
            repeat {
                again = false
                await readRecent()
            } while again
            syncing = nil
        }
        syncing = task
        await task.value
    }

    private func readRecent() async {
        let store = NightStore.shared
        store.closeStaleNight()
        let pending = store.recentFinished
        guard let earliest = pending.map({ $0.plan.start }).min() else { return }
        let end = Date()
        let predicate = HKQuery.predicateForSamples(withStart: earliest, end: end)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: predicate)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        do {
            let results = try await query.result(for: health)
            let stages: Set<Int> = [HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                                    HKCategoryValueSleepAnalysis.asleepREM.rawValue]
            let spans = results.compactMap { s -> SleepSpan? in
                guard stages.contains(s.value), s.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true,
                      s.sourceRevision.productType?.hasPrefix("Watch") == true ||
                      s.device?.model == "Watch" else { return nil }
                return SleepSpan(s.startDate, s.endDate)
            }
            // Merge into the live records, even if the user archived a night during the query.
            store.mergeHealth(spans, requested: Set(pending.map { $0.plan.start }))
        } catch {
            store.healthStatus = "건강 기록 조회 대기 중 · 다음 실행 때 다시 시도해요"
        }
    }
}
