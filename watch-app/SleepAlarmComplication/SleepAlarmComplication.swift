import SwiftUI
import WidgetKit

/// 워치 페이스 컴플리케이션. 상태를 보여 주는 것 외에, 활성 워치 페이스에 있으면
/// 백그라운드 새로고침을 시간당 약 4회 받을 수 있게 해 준다 (애플 문서, 설계 문서 참고).
struct ComplicationEntry: TimelineEntry {
    let date: Date
    let phase: String?
    let onset: Date?
    let alarm: Date?
}

struct Provider: TimelineProvider {
    private let defaults = UserDefaults(suiteName: "group.com.example.sleepalarm")

    func placeholder(in context: Context) -> ComplicationEntry {
        ComplicationEntry(date: Date(), phase: "asleep", onset: Date(), alarm: Date().addingTimeInterval(6 * 3600))
    }

    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> ComplicationEntry {
        ComplicationEntry(date: Date(),
                          phase: defaults?.string(forKey: "phase"),
                          onset: defaults?.object(forKey: "onset") as? Date,
                          alarm: defaults?.object(forKey: "alarm") as? Date)
    }
}

struct ComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ComplicationEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(inlineText)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                if let onset = entry.onset { Text("잠듦 \(onset, style: .time)") }
                if let alarm = entry.alarm { Text("알람 \(alarm, style: .time)") }
            }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: entry.onset == nil ? "bed.double" : "moon.zzz.fill")
            }
        }
    }

    private var title: String {
        switch entry.phase {
        case "recording": return "기록 중"
        case "asleep": return "잠듦"
        case "ringing": return "알람"
        default: return "수면 알람"
        }
    }

    private var inlineText: String {
        if let alarm = entry.alarm, entry.phase != nil {
            return "\(title) · \(alarm.formatted(date: .omitted, time: .shortened))"
        }
        return title
    }
}

@main
struct SleepAlarmComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SleepAlarmComplication", provider: Provider()) { entry in
            ComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("수면 알람")
        .description("잠든 시각과 알람 시각")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular, .accessoryCorner])
    }
}
