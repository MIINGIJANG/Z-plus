"""Exercise archive files with a fake motion recorder and isolated filesystem."""
from pathlib import Path
import tempfile,subprocess
root=Path(__file__).resolve().parents[1]
src=(root/'SleepAlarm Watch App/MotionArchive.swift').read_text().replace('import CoreMotion','').replace('import SleepOnsetCore','')
src=src.replace('FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]','URL(fileURLWithPath:CommandLine.arguments[1])')
src+="""
struct CMRecordedAccelerometerData {
    let startDate: Date
    let acceleration = (x:0.25,y:0.0,z:1.0)
}
class CMSensorRecorder {
    static var origin = Date().addingTimeInterval(-9000)
    func accelerometerData(from:Date,to:Date)->[Any]? {
        if from == Self.origin.addingTimeInterval(300) {return nil}
        return [from,from,from.addingTimeInterval(0.02),to].map { CMRecordedAccelerometerData(startDate:$0) }
    }
}
@main struct Runner {
 static func main() async throws {
    let start = CMSensorRecorder.origin
    let archive = MotionArchive.shared
    let a = try await archive.collect(start:start,end:start.addingTimeInterval(300),budget:2)
    precondition(a.samples==2 && a.seconds==300)
    for _ in 0..<2 {
        let b = try await MotionArchive().collect(start:start,end:start.addingTimeInterval(725),budget:2)
        precondition(b.samples==4 && b.seconds==725 && b.empty==1)
    }
    let path = CommandLine.arguments[1]+"/Wrist/"+String(Int(start.timeIntervalSince1970))
    let files = try FileManager.default.contentsOfDirectory(atPath:path)
    precondition(Set(files)==["index.json","0.bin","300.bin","600.bin"])
    await archive.remove(start)
    precondition(!FileManager.default.fileExists(atPath:path))
    print("PASS motion archive timestamps, gaps, restart, partial final block, cancellation")
 }
}
"""
with tempfile.TemporaryDirectory() as d:
    f=Path(d)/'Replay.swift'
    f.write_text(src)
    subprocess.run(['swiftc','-parse-as-library','-module-cache-path',root/'SleepOnsetCore/.build/cache',root/'SleepOnsetCore/Sources/SleepOnsetCore/MotionLog.swift',f,'-o',d+'/test'],check=True)
    subprocess.run([d+'/test',d],check=True)
