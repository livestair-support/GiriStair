import SwiftUI

/// 設定の「iCloud同期」の行（LiveStair の AccountSyncControls と同じく、オン・オフをその場で切り替える。別の画面は開かない）。
struct GiriAccountSyncRow: View {
    @EnvironmentObject private var accountSync: AccountSyncCoordinator
    @EnvironmentObject private var store: GiriStore
    /// オンにしている途中（ログインの確認中も、スイッチはオンに見せる）。
    @State private var isTurningOn = false
    @State private var showingSignOutConfirmation = false

    private let color = AppSectionAccent.artist

    /// 今日は時刻だけ、ほかの日は日付も。
    private static func syncedAtText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "H:mm" : "M/d H:mm"
        return formatter.string(from: date)
    }

    private var showsConflict: Binding<Bool> {
        Binding(get: { accountSync.pendingConflict != nil }, set: { _ in })
    }

    private var isOn: Binding<Bool> {
        Binding(get: { accountSync.isLoggedIn || isTurningOn }, set: { newValue in
            if newValue {
                guard !accountSync.isLoggedIn else { return }
                isTurningOn = true
                Task {
                    await accountSync.beginSignIn()
                    // 上書きの確認を待っているあいだは、オンのまま。
                    if accountSync.pendingConflict == nil { isTurningOn = false }
                }
            } else if accountSync.isLoggedIn {
                showingSignOutConfirmation = true
            } else {
                accountSync.cancelSignIn()
                isTurningOn = false
            }
        })
    }

    var body: some View {
        Group {
            if accountSync.isAvailable && store.loaded {
                Toggle(isOn: isOn) {
                    HStack(spacing: 4) {
                        Text("iCloud同期").font(.body).foregroundColor(.primary)
                        AppInfoButton(title: "iCloud同期",
                                      message: "同じApple Accountの iPhone・iPad とデータを同期します。アプリを開いているあいだは、変更の数秒後に送り、20秒ごとにほかの端末の変更を受け取ります。",
                                      tintColor: color)
                    }
                }
                .tint(color)
                .disabled(accountSync.isApplying || (accountSync.isBusy && !accountSync.isCheckingConnection))
                .accessibilityIdentifier("account-sync.toggle")

                if accountSync.isBusy, let progress = accountSync.progressText {
                    HStack(spacing: 8) {
                        Text("状態").font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                        Spacer(minLength: 8)
                        ProgressView()
                        Text(progress).font(.subheadline).foregroundColor(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                } else if let status = accountSync.status {
                    HStack(spacing: 4) {
                        Text("状態").font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                        AppInfoButton(title: "iCloud同期", message: status, tintColor: color)
                        Spacer(minLength: 8)
                        Text(accountSync.isLoggedIn ? "同期できませんでした" : "オンにできませんでした")
                            .font(.subheadline).foregroundColor(.red)
                    }
                } else if accountSync.isLoggedIn, let lastSyncedAt = accountSync.lastSyncedAt {
                    HStack(spacing: 8) {
                        Text("最後の同期").font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                        Spacer(minLength: 8)
                        Text(Self.syncedAtText(lastSyncedAt)).font(.subheadline).foregroundColor(.secondary).monospacedDigit()
                    }
                } else if accountSync.needsReconnect, !isTurningOn {
                    HStack(spacing: 4) {
                        Text("状態").font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                        AppInfoButton(title: "iCloud同期",
                                      message: "同期の仕組みを新しくしました。もう一度オンにしてください。",
                                      tintColor: color)
                        Spacer(minLength: 8)
                        Text("もう一度オンにしてください").font(.subheadline).foregroundColor(.orange)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    Text("iCloud同期").font(.body).foregroundColor(.primary)
                    AppInfoButton(title: "iCloud同期",
                                  message: accountSync.isAvailable
                                    ? "保存データを読み込めないため、iCloud同期を使えません。"
                                    : "このビルドではiCloud同期を使えません。同期に対応したバージョンに更新すると、ここでオンにできます。",
                                  tintColor: color)
                    Spacer(minLength: 8)
                    Text("使えません").font(.subheadline).foregroundColor(.secondary)
                        .accessibilityIdentifier("account-sync.unavailable")
                }
            }
        }
        .onChange(of: accountSync.isLoggedIn) { _, isLoggedIn in
            if isLoggedIn { isTurningOn = false }
        }
        .alert("データを上書きしますか？", isPresented: showsConflict, presenting: accountSync.pendingConflict) { _ in
            Button("キャンセル", role: .cancel) {
                accountSync.cancelSignIn()
                isTurningOn = false
            }
            Button("上書きしてオン", role: .destructive) {
                Task {
                    await accountSync.confirmSignIn()
                    isTurningOn = false
                }
            }
        } message: { conflict in
            Text(conflict.message)
        }
        .alert("iCloud同期をオフにしますか？", isPresented: $showingSignOutConfirmation) {
            Button("オフにする", role: .destructive) { accountSync.signOut() }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("この端末のデータはそのまま残ります。オフにした後の変更は、ほかの端末に反映されません。")
        }
    }
}
