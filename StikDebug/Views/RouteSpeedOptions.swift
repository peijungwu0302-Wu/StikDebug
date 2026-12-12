import SwiftUI

enum RouteSpeedPreset: Double, CaseIterable {
    case walking = 5, jogging = 9, cycling = 18.6, driving = 40
    var title: String {
        switch self {
        case .walking: return L10n.text("步行")
        case .jogging: return L10n.text("慢跑")
        case .cycling: return L10n.text("腳踏車")
        case .driving: return L10n.text("開車")
        }
    }
}

extension View {
    func speedOptions(_ change: @escaping (Double) -> Void) -> some View {
        contextMenu {
            ForEach(RouteSpeedPreset.allCases, id: \.self) { speed in
                Button("\(speed.title) · \(speed.rawValue.formatted(.number.precision(.fractionLength(1)))) km/h") {
                    change(speed.rawValue)
                }
            }
        }
        .accessibilityActions {
            ForEach(RouteSpeedPreset.allCases, id: \.self) { speed in
                Button("\(speed.title) · \(speed.rawValue.formatted()) km/h") { change(speed.rawValue) }
            }
        }
        .accessibilityHint(L10n.text("點一下輸入速度，長按選擇常用速度"))
    }
}

struct SpeedInput: View {
    let value: Double
    var ownsKeyboard = true
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField(value.formatted(.number.precision(.fractionLength(1))), text: $text)
            .accessibilityLabel(L10n.text("速度"))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(width: 84, height: 44)
            .focused($editing)
            .onChange(of: editing, initial: true) { previous, active in
                if previous && !active, let number = PlaybackSpeedEntryPolicy.committedValue(text, preserving: value) {
                    commit(number)
                }
                text = active ? "" : value.formatted(.number.precision(.fractionLength(1)))
            }
            .onChange(of: value) { _, new in
                if !editing { text = new.formatted(.number.precision(.fractionLength(1))) }
            }
            .speedOptions { number in text = ""; editing = false; commit(number) }
            .toolbar {
                if editing && ownsKeyboard {
                    ToolbarItem(placement: .keyboard) {
                        Button(L10n.text("完成")) { editing = false }
                    }
                }
            }
    }
}

struct LapProgress {
    let meters: Double
    let remaining: Int?

    init(distance: Double, traveled: Double, speed: Double, mode: RoutePlaybackMode, state: PlaybackRunState) {
        let total = distance.isFinite ? max(0, distance) : 0
        meters = state == .completed ? total : PlaybackMath.distanceOnRoute(
            traveled: traveled.isFinite ? traveled : 0, total: total, mode: mode)
        let seconds = (total - meters) / PlaybackMath.metersPerSecond(kmh: speed)
        remaining = [.running, .paused, .completed].contains(state) && total > 0 &&
            speed.isFinite && seconds.isFinite && seconds < Double(Int.max) ? Int(ceil(max(0, seconds))) : nil
    }

    var eta: String? {
        guard let remaining else { return nil }
        let time = remaining >= 3600
            ? String(format: "%d:%02d:%02d", remaining / 3600, remaining / 60 % 60, remaining % 60)
            : String(format: "%02d:%02d", remaining / 60, remaining % 60)
        return L10n.format("本圈剩餘 %@", time)
    }
}
