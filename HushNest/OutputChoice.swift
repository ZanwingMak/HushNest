import SwiftUI

enum AlarmOutput: String, CaseIterable {
    case headphones, speaker
    var title: String { self == .speaker ? L("扬声器") : L("仅耳机") }
    var symbol: String { self == .speaker ? "speaker.wave.2" : "headphones" }
    var detail: String {
        self == .speaker ? L("助眠音、试听和闹钟都会外放，请先调低音量。") : L("断开耳机即停止，不切换到扬声器。")
    }
}

struct OutputChoice: View {
    @EnvironmentObject private var store: RestStore
    @Environment(\.nestTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var selection: AlarmOutput?
    var editing = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if editing {
                        Button(L("取消")) { dismiss() }.frame(minHeight: 36)
                    }
                    Color.clear.frame(height: min(196, max(108, geometry.size.height * 0.23)))
                        .overlay { Image("OutputLandscape").resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityHidden(true)
                    Text(L("在哪里响铃？")).font(.largeTitle.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 10) {
                        ForEach(AlarmOutput.allCases, id: \.self) { output in option(output) }
                    }
                    Label(selection == .speaker ? L("先检查音量，再用短计时试一次。") : L("请确认连接的是耳机，部分音箱也会被识别为耳机。"), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(selection == .speaker ? L("确认外放") : L("使用耳机")) {
                        guard let selection else { return }
                        store.chooseOutput(selection)
                        if editing { dismiss() }
                    }.buttonStyle(NestButtonStyle()).disabled(selection == nil || store.session != nil)
                    if !editing { Text(L("可在设置中更改。")).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
                }
                .frame(maxWidth: 490).padding(22)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }.background(theme.background)
        .onAppear { selection = store.output ?? .headphones }
        #if os(macOS)
        .frame(minWidth: 500, idealWidth: 540, minHeight: 480, idealHeight: 660)
        #endif
    }

    /// 选择只更新草稿，确认前不切换音频设备，也不播放示例音。
    private func option(_ output: AlarmOutput) -> some View {
        let chosen = selection == output
        return Button { selection = output } label: {
            HStack(spacing: 14) {
                Image(systemName: output.symbol).font(.title2).foregroundStyle(theme.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 5) {
                    Text(output.title).font(.headline)
                    Text(output.detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(chosen ? theme.accent : Color.secondary)
            }.padding(16).background(theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(chosen ? theme.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
