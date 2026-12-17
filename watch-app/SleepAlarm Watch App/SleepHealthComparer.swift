import Foundation
import HealthKit

/// 개인 보정 자리: 건강 앱 수면 기록의 '처음 잠든 시각' 을 읽어 감지값과 비교한다.
/// 1차 버전에서는 아침 화면에 보여 주고, 고친 값이 없을 때 다음 밤 창 위치 계산에 쓴다.
/// (애플 수면 기록이 워치 안 건강 저장소에 언제 들어오는지는 기기에서 확인 필요)
enum SleepHealthComparer {
    private static let store = HKHealthStore()

    static func firstAsleep(after start: Date) async -> Date? {
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return nil }
        do {
            try await store.requestAuthorization(toShare: [], read: [type])
        } catch {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: start.addingTimeInterval(14 * 3600))
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                let first = (samples as? [HKCategorySample])?.first { asleep.contains($0.value) }
                cont.resume(returning: first?.startDate)
            }
            store.execute(q)
        }
    }
}
