import SwiftUI

struct PlaceStorageView: View {
    @AppStorage(PlaceCachePolicy.limitKey) private var limit = 0
    @AppStorage(PlaceCachePolicy.intervalKey) private var interval = 0
    @State private var age = 90
    @State private var stats: PlaceCacheStats?
    @State private var message: String?
    @State private var working = false
    @State private var confirmation: Operation?
    @State private var cutoff = Date()

    private enum Operation: Identifiable {
        case clear, prune, limit(Int)
        var id: String { String(describing: self) }
    }

    private func bytes(_ size: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private func period(_ days: Int) -> String {
        days == 0 ? L10n.text("不限制") : L10n.format("%d 天", days)
    }

    var body: some View {
        Form {
            Section(L10n.text("地點快取")) {
                if let stats {
                    LabeledContent(L10n.text("資料庫大小"), value: bytes(stats.bytes))
                    if limit > 0 {
                        ProgressView(value: min(1, Double(stats.bytes) / Double(limit * 1_000_000)))
                    }
                    LabeledContent(L10n.text("已快取地點"), value: stats.count.formatted())
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if working { ProgressView() }
                Button(L10n.text("重新統計")) { reload() }
            }
            Section {
                Picker(L10n.text("快取容量上限"), selection: Binding(get: { limit }, set: { next in
                    if next > 0 && (stats?.bytes ?? Int.max) > next * 1_000_000 {
                        confirmation = .limit(next)
                    } else {
                        perform(.limit(next))
                    }
                })) {
                    ForEach(PlaceCachePolicy.limits, id: \.self) { mb in
                        Text(mb == 0 ? L10n.text("不限制") : "\(mb) MB").tag(mb)
                    }
                }
                Picker(L10n.text("資料更新週期"), selection: $interval) {
                    ForEach(PlaceCachePolicy.intervals, id: \.self) { days in
                        Text(period(days)).tag(days)
                    }
                }
                Button(L10n.text("下次使用時更新地點資料")) {
                    update {
                        try await PlaceInfoResolver.shared.markForRefresh()
                        return L10n.text("已排定更新，查詢失敗時保留舊資料。")
                    }
                }
            } footer: {
                Text(L10n.text("預設不限容量、不過期。指定週期後僅在使用時更新。設定容量上限後優先清理較久未使用的非收藏地點快取。"))
            }
            Section {
                Picker(L10n.text("未使用超過"), selection: $age) {
                    ForEach([30, 90, 180, 365], id: \.self) { days in
                        Text(period(days)).tag(days)
                    }
                }
                if let stats {
                    Text(L10n.format("符合 %d 筆，資料量約 %@", stats.removable, bytes(stats.estimatedBytes)))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(L10n.text("清除未使用的快取"), role: .destructive) { confirmation = .prune }
                    .disabled((stats?.removable ?? 0) == 0)
                Button(L10n.text("清除所有地點快取"), role: .destructive) { confirmation = .clear }
                    .disabled((stats?.count ?? 0) == 0)
            } footer: {
                Text(L10n.text("清理不會刪除收藏、最近位置或路線。空資料庫仍會使用少量空間。"))
            }
        }
        .disabled(working)
        .navigationTitle(L10n.text("儲存空間"))
        .onChange(of: age, initial: true) { _, _ in reload() }
        .alert(item: $confirmation) { operation in
            let title: String
            switch operation {
            case .limit(let mb): title = L10n.format("縮減至 %d MB 並清理快取？", mb)
            case .clear: title = L10n.text("清除所有地點快取")
            case .prune: title = L10n.text("清除未使用的快取")
            }
            return Alert(title: Text(title),
                         message: Text(L10n.text("清理不會刪除收藏、最近位置或路線。空資料庫仍會使用少量空間。")),
                         primaryButton: .destructive(Text(L10n.text("清除"))) { perform(operation) },
                         secondaryButton: .cancel(Text(L10n.text("取消"))))
        }
    }

    private func reload() {
        cutoff = Date().addingTimeInterval(-Double(age) * 86_400)
        update { nil }
    }

    private func perform(_ operation: Operation) {
        let date = cutoff
        update {
            switch operation {
            case .limit(let mb): try await PlaceInfoResolver.shared.setCapacity(mb)
            case .clear: try await PlaceInfoResolver.shared.clearCache(before: nil)
            case .prune: try await PlaceInfoResolver.shared.clearCache(before: date)
            }
            return nil
        }
    }

    private func update(_ change: @escaping () async throws -> String?) {
        working = true
        message = nil
        Task { @MainActor in
            defer { working = false }
            do {
                message = try await change()
                stats = try await PlaceInfoResolver.shared.statistics(before: cutoff)
            } catch {
                stats = nil
                message = L10n.text("暫時無法存取快取，請稍後重試。")
            }
        }
    }
}
