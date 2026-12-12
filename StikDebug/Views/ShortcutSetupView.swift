import SwiftUI
import UIKit

enum ExpiryWarning {
    case unknown, hidden, soon, urgent, expired
    static func evaluate(_ expiration: Date?, now: Date) -> Self {
        guard let expiration else { return .unknown }
        let left = expiration.timeIntervalSince(now)
        if left <= 0 { return .expired }
        if left <= 43200 { return .urgent }
        return left <= 172800 ? .soon : .hidden
    }
    var message: String? {
        switch self {
        case .unknown, .hidden: return nil
        case .soon: return L10n.text("簽名將於 48 小時內到期")
        case .urgent: return L10n.text("簽名將於 12 小時內到期，請儘快刷新")
        case .expired: return L10n.text("簽名已到期")
        }
    }
}

enum OfficialShortcutCatalog: String, CaseIterable {
    case off = "RouteLocationDataOff", on = "RouteLocationDataOn"
    case refresh = "Sidestore Only Refresh", reminders = "Sidestore刷新", daily = "每天早上五點執行Sidestore刷新"

    var link: URL {
        let token: String
        switch self {
        case .off: token = "1b57fd26b6914ba3b205be271641b7c7"
        case .on: token = "fb4edf9362fd4d858564f185ca0cb5ee"
        case .refresh: token = "b0b387c56a5b4fa7846b6a4b1895dea3"
        case .reminders: token = "b3c2464ab2e64ca99da73194efeb826a"
        case .daily: token = "63c5148cef1d491dbb107e53115bedc5"
        }
        return URL(string: "https://www.icloud.com/shortcuts/" + token)!
    }

    static func runURL(_ name: String) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let encoded = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }
        return URL(string: "shortcuts://run-shortcut?name=" + encoded)
    }
}

struct ShortcutSetupView: View {
    @AppStorage("RouteLocation.refreshShortcut") private var name = OfficialShortcutCatalog.refresh.rawValue
    private func install(_ item: OfficialShortcutCatalog) -> some View {
        Link(item.rawValue, destination: item.link)
    }

    static func openSideStore() {
        UIApplication.shared.open(URL(string: "sidestore://")!) { opened in
            if !opened {
                Task { @MainActor in ToastManager.shared.show(L10n.text("未偵測到 SideStore App。"), kind: .info) }
            }
        }
    }

    var body: some View {
        Form {
            Section(L10n.text("行動網路輔助連線")) {
                install(.off)
                install(.on)
                Text(L10n.text("加入兩個捷徑後，到連線與系統診斷核對名稱並執行安全測試。開啟連結不代表已安裝。"))
                DisclosureGroup(L10n.text("手動設定回呼")) {
                    Text(L10n.text("切換行動數據後加入「打開 URL」，將方括號和內容換成真正的「捷徑輸入」變數。"))
                    ForEach(["data-off", "data-on"], id: \.self) { phase in
                        Button(L10n.format("複製 %@ 回呼", phase)) {
                            let input = L10n.text("捷徑輸入")
                            UIPasteboard.general.string = "routelocation://bootstrap-callback?tx=[\(input)]&phase=\(phase)&status=success"
                        }
                    }
                }
            }
            Section(L10n.text("簽名與更新")) {
                install(.refresh)
                Text(L10n.text("建議先用不含提醒的範本。匯入後請重新選擇本機 LocalDevVPN 和 SideStore 的刷新所有 App 動作。"))
                TextField(L10n.text("刷新捷徑名稱"), text: $name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                DisclosureGroup(L10n.text("進階自動化")) {
                    install(.reminders)
                    install(.daily)
                    Text(L10n.text("先建立名為「Sidestore需要刷新」的提醒事項。提醒版將日期設為五天後，並非實際到期日。請在捷徑的自動化中自行建立每天 05:00 執行 Sidestore刷新 的個人自動化。"))
                }
            }
        }.navigationTitle(L10n.text("官方捷徑範本"))
    }
}

struct ShortcutRefreshControl: View {
    @ObservedObject var model: RouteLocationModel
    @ObservedObject var signing: SigningStatusService
    @ObservedObject var refresh: SelfRefreshCoordinator
    @AppStorage("RouteLocation.refreshShortcut") private var name = OfficialShortcutCatalog.refresh.rawValue
    @State private var confirming = false
    @State private var feedback: String?
    @Environment(\.scenePhase) private var phase

    private var permitted: Bool {
        model.pendingBootstrapTargetCoordinate == nil && !model.simulationMode.isSimulating && !model.isAnyRouteActive && !refresh.state.isBusy &&
        model.connectionMonitor.currentTransport == .wifi &&
        (model.connectionMonitor.usesVPNInterface || LocationDataPathHealth.shared.hasRecentSuccess)
    }

    var body: some View {
        NavigationLink(L10n.text("官方捷徑範本")) { ShortcutSetupView() }
        Button(L10n.text("透過捷徑刷新")) { confirming = true }
            .confirmationDialog(L10n.format("執行 %@ 可能中斷 App，是否繼續？", name),
                                isPresented: $confirming, titleVisibility: .visible) {
                Button(L10n.text("透過捷徑刷新")) { run() }
                Button(L10n.text("取消"), role: .cancel) {}
            }
            .onChange(of: phase) { _, current in
                if current == .active {
                    refresh.checkPendingVerificationOnLaunch()
                    feedback = nil
                }
            }
        if let feedback { Text(feedback).font(.footnote) }
        if refresh.state == .unconfirmed && refresh.hasPendingVerification {
            Button(L10n.text("重新檢查簽名期限")) {
                refresh.checkPendingVerificationOnLaunch()
            }
        }
        if refresh.state != .idle { Text(refresh.state.statusText).font(.footnote) }
    }

    private func run() {
        guard permitted else {
            feedback = L10n.text("請先結束模擬、連接 Wi-Fi 並檢查 LocalDevVPN。也可手動開啟 SideStore。")
            return
        }
        guard let url = OfficialShortcutCatalog.runURL(name) else {
            feedback = L10n.text("請先設定刷新捷徑名稱。")
            return
        }
        signing.refreshSigningStatus()
        guard let expiration = signing.profileInfo?.expirationDate else {
            feedback = L10n.text("無法讀取描述檔，請手動開啟 SideStore。")
            return
        }
        guard let operation = refresh.persistPendingVerification(currentExpiration: expiration) else {
            feedback = L10n.text("尚未確認刷新，請在 SideStore 檢查期限。")
            return
        }
        feedback = nil
        UIApplication.shared.open(url) { opened in
            if !opened { refresh.cancelFailedOpen(operation) }
        }
    }
}
