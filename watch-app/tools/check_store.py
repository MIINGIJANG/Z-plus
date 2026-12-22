"""Exercise live NightStore code with filesystem isolation and platform services stubbed."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
root=Path(__file__).resolve().parents[1]
app=root/'SleepAlarm Watch App'
source=(app/'NightStore.swift').read_text()
source=source.replace("import WidgetKit","").replace("import SleepOnsetCore","")
source=source.replace("FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]", "URL(fileURLWithPath: CommandLine.arguments[1])")
source=source.replace("let d = UserDefaults(suiteName: Self.appGroup)", "let d: UserDefaults? = nil").replace("WidgetCenter.shared.reloadAllTimelines()","")
stub="""
import Foundation
struct NightController { static let shared = NightController(); func scheduleNextRefresh() {} }
struct SleepHealthComparer {
 static let shared = SleepHealthComparer()
 let enabled = true
 func sync() async {}
}
actor MotionArchive {
 static let shared = MotionArchive()
 struct Progress { var seconds = 0; var samples = 0; var empty = 0 }
 func collect(start:Date, end:Date, budget:Double) throws -> Progress { Progress() }
 func prune() {}
 func remove(_ d:Date) {}
}
"""
test="""
@main struct StoreChecks {
 @MainActor static func main() throws {
    let store = NightStore.shared
    let last = Date().addingTimeInterval(-8*3600)
    var raw = last
    var first = last
    for i in 0..<10 {
        let start = last.addingTimeInterval(Double(i-9)*86400)
        let plan = AlarmPlanner.plan(start:start, sleepDuration:7*3600, latestWake:nil, latencyHistory:store.profile.latencies)
        var engine = NightEngine(startDate:start)
        for j in 0...4800 {
            let a = j<900 ? sin(Double(j)*2.3) : 0
            engine.ingest(date:start.addingTimeInterval(Double(j)*0.5),x:a,y:0,z:1)
        }
        raw = engine.onsetDate!
        first = raw.addingTimeInterval(-240)
        let offset = store.profile.offset
        var n = NightStore.Night(plan:plan,engine:engine,phase:.finished,rangAt:start.addingTimeInterval(7*3600),appliedOffset:offset)
        n.decide(at:start.addingTimeInterval(3600))
        precondition(store.save(n))
        if i==9 {
            precondition(offset == -240)
            precondition(n.estimate == first)
            precondition(n.decision?.target == first.addingTimeInterval(7*3600))
            break
        }
        // Model the morning comparison while this night is still in the query horizon.
        var labeled = n
        labeled.healthKitOnset = first
        store.save(labeled)
        store.archiveCurrent()
        store.reload()
        precondition(store.profile.pairs.count == i+1)
    }
    let spans = [SleepSpan(first,first.addingTimeInterval(3600))]
    store.mergeHealth([],requested:[last])
    precondition(store.current?.healthKitOnset == nil)
    store.archiveCurrent()
    for _ in 0..<3 {store.mergeHealth(spans,requested:[last]);store.reload()}
    precondition(store.history.nights.count == 10 && store.profile.pairs.count == 10)
    precondition(store.history.nights.last?.healthKitOnset == first)
    precondition(store.history.nights.last?.engine.onsetDate == raw)
    precondition(store.history.nights.last?.estimate == first)
    var copy = store.history.nights.last!
    copy.correctedOnset = raw.addingTimeInterval(90)
    store.save(copy)
    store.mergeHealth([SleepSpan(raw,raw.addingTimeInterval(3600))],requested:[last])
    precondition(store.current?.pair?.residual == 90)
    store.archiveCurrent()
    store.reload()
    precondition(store.profile.pairs.count == 10 && store.history.nights.count == 10)
    precondition(store.history.nights.last?.correctedOnset == raw.addingTimeInterval(90))
    print("PASS 10-night replay, frozen offset, alarm target, reload, delayed HealthKit merge, deduplication, manual priority")
 }
}
"""
with TemporaryDirectory() as d:
    f=Path(d)/'Store.swift'
    f.write_text(stub+source+test)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-module-cache-path',root/'SleepOnsetCore/.build/cache',*sorted((root/'SleepOnsetCore/Sources/SleepOnsetCore').glob('*.swift')),f,'-o',d+'/store'],check=True)
    subprocess.run([d+'/store',d],check=True)
