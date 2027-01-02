import SwiftUI

struct HistoryView: View {
    @Environment(\.nestTheme) private var theme
    @EnvironmentObject private var store: RestStore
    @State private var confirmClear = false
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 32) {
                        metric("\(store.completedCount)", L("完成休息"))
                        metric("\(store.totalMinutes)", L("累计分钟"))
                    }.padding(.bottom, 10)
                    if store.records.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "leaf").font(.system(size: 48, weight: .ultraLight)).foregroundStyle(theme.accent)
                            Text(L("从片刻安静开始")).font(.headline)
                            Text(L("结束一次休息后，足迹会出现在这里。\n所有记录只保存在这台 iPhone 上。"))
                                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(4)
                                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity).padding(.vertical, 48).accessibilityIdentifier("history.empty")
                    } else {
                        TimelineView(.everyMinute) { context in
                            recentWeek(ending: context.date)
                        }
                        ForEach(store.records) { record in
                            NestCard {
                                HStack(spacing: 16) {
                                    Image(systemName: record.completed ? "checkmark.circle" : "stop.circle")
                                        .font(.title2).foregroundStyle(theme.accent)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(record.completed ? L("完成一段休息") : L("提前结束")).font(.subheadline.weight(.medium))
                                        Text(record.startedAt.formatted(date: .abbreviated, time: .shortened) + " · " + record.sound.title)
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text((record.seconds ?? record.minutes * 60) < 60 ? LF("%@ 秒", String(describing: record.seconds ?? 0)) : LF("%@ 分", String(describing: record.minutes))).font(.subheadline.monospacedDigit())
                                }
                            }.accessibilityIdentifier("history.record")
                        }
                        Button(L("清空本机记录"), role: .destructive) { confirmClear = true }.frame(minHeight: 44)
                            .accessibilityIdentifier("history.clear")
                    }
                }.padding(24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }.background(theme.background).navigationTitle(L("休息足迹"))
                .confirmationDialog(L("清空所有休息记录？"), isPresented: $confirmClear, titleVisibility: .visible) {
                    Button(L("清空记录"), role: .destructive) { store.clearHistory() }
                } message: { Text(L("此操作只删除这台设备上的记录，无法恢复。")) }
        }
    }

    /// 按本地日历聚合最近七天的实际休息秒数，跨日记录计入开始日。
    private func recentWeek(ending date: Date) -> some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: date)
        let days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        var totals: [Date: Int] = [:]
        for record in store.records {
            totals[calendar.startOfDay(for: record.startedAt), default: 0] += record.seconds ?? record.minutes * 60
        }
        let peak = max(1, days.map { totals[$0, default: 0] }.max() ?? 0)
        return VStack(alignment: .leading, spacing: 16) {
            Text(L("最近七天")).font(.headline)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days, id: \.self) { day in
                    let seconds = totals[day, default: 0]
                    VStack(spacing: 8) {
                        Text(seconds == 0 ? "–" : (seconds < 60 ? "<1" : String(seconds / 60)))
                            .font(.caption.monospacedDigit())
                        Capsule().fill(theme.accent.opacity(day == today ? 1 : 0.5))
                            .frame(width: 12, height: max(3, 64 * CGFloat(seconds) / CGFloat(peak)))
                        Text(day, format: .dateTime.weekday(.narrow)).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.formatted(.dateTime.day().month().weekday()))
                        .accessibilityValue(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds])))
                }
            }
        }.padding(18).background(theme.card, in: RoundedRectangle(cornerRadius: 18))
    }

    /// 展示本机休息统计并保留完整可访问文本。
    private func metric(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(value).font(.system(.largeTitle, design: .rounded).weight(.light)).monospacedDigit().foregroundStyle(theme.accent)
            Text(title).font(.footnote).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
}
