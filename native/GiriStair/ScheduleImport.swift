import SwiftUI
import WebKit

struct GiriScheduleSource: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// 公開ページを1つずつ開く。ログイン情報や表示したページは保存しない。
@MainActor
private final class GiriScheduleReader: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var items: [GiriScheduleItem] = []
    @Published var loading = false
    @Published var error: String?
    @Published var showsPage = false
    @Published var period: GiriSchedulePeriod = .upcoming
    @Published private(set) var currentURL: URL?
    private(set) var origin: URL?
    private var readTask: Task<Void, Never>?
    lazy var view: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
        web.navigationDelegate = self
        return web
    }()

    func open(_ url: URL) {
        readTask?.cancel()
        items = []
        currentURL = nil
        origin = url
        loading = true
        error = nil
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
    }

    func stop() {
        readTask?.cancel()
        view.stopLoading()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let target = action.request.url, giriScheduleURL(target.absoluteString) != nil,
              target.host?.lowercased() == origin?.host?.lowercased(), action.request.httpMethod == "GET" else {
            decisionHandler(.cancel)
            error = "登録したサイトの公開ページだけを開けます。"
            loading = false
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { webView.load(action.request) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        readTask?.cancel()
        currentURL = nil
        items = []
        loading = true
        error = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    private func fail(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        loading = false
        self.error = "予定一覧を開けませんでした。URLと公開範囲を確認してください。"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { read(afterLoad: true) }

    func read(afterLoad: Bool = false) {
        readTask?.cancel()
        loading = true
        error = nil
        readTask = Task { [weak self] in
            if afterLoad { try? await Task.sleep(for: .milliseconds(1300)) }
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { loading = false } }
            do {
                guard let page = view.url, page.host?.lowercased() == origin?.host?.lowercased(),
                      let json = try await view.evaluateJavaScript(Self.links) as? String else {
                    throw GiriEventPageFetchError.unreadable
                }
                let result = try await Task.detached(priority: .userInitiated) {
                    let links = try JSONDecoder().decode([GiriScheduleLink].self, from: Data(json.utf8))
                    return giriScheduleItems(links, page: page)
                }.value
                guard !Task.isCancelled else { return }
                currentURL = page
                items = result
                if !result.contains(where: { $0.period == period }) { period = result.first?.period ?? .upcoming }
                showsPage = result.isEmpty || (showsPage && afterLoad && page != origin)
                if result.isEmpty {
                    error = "一覧のリンクが見つかりません。元のページで予定の欄か会の詳細を開いてください。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "予定一覧を読み取れませんでした。会のURLからも登録できます。"
                showsPage = true
            }
        }
    }

    // リンクと同じ行の日付・参加状況、直近の見出しだけを取得する。サイト固有のクラス名には依存しない。
    private static let links = #"""
    (() => {
        const rows = [];
        let heading = "";
        for (const element of document.querySelectorAll("h1,h2,h3,h4,h5,h6,[role=heading],a[href]")) {
            if (element.tagName !== "A") {
                const text = (element.textContent || "").trim().slice(0, 80);
                if (/過去|参加履歴|終了した|今後|これから|開催予定|みんなのイベント|おすすめ|オススメ|関連イベント|近日開催|注目のイベント|人気のイベント|新着イベント/.test(text)) heading = text;
                else if (/^H[12]$/.test(element.tagName) && !element.querySelector("a")) heading = "";
                continue;
            }
            const href = element.href;
            if (typeof href !== "string" || !href.startsWith("https://") || element.closest("nav,footer,aside")) continue;
            const title = ((element.innerText || element.textContent || "").trim() || element.title ||
                element.getAttribute("aria-label") || element.querySelector("img[alt]")?.alt || "").slice(0, 240);
            if (!title) continue;
            let row = element;
            for (let i = 0; i < 5 && row.parentElement; i++) {
                const parent = row.parentElement;
                if (parent.textContent.length > 900) break;
                const anchors = parent.querySelectorAll("a[href]");
                if (anchors.length > 6) break;
                const paths = new Set(Array.from(anchors)
                    .filter(a => /\/(events?|meetups?|contests?|tournaments?|schedules?|ogiri|oogiri)\//i.test(a.pathname))
                    .map(a => a.pathname));
                if (paths.size > 1 || (paths.size === 0 && anchors.length > 1 && !parent.matches("li,article,tr"))) break;
                row = parent;
                if (row.matches("li,article,tr,[itemtype$='Event']")) break;
            }
            const time = row.querySelector("time[datetime]")?.dateTime || "";
            const markers = Array.from(row.querySelectorAll("img[alt], [aria-label], [title]"))
                .flatMap(node => [node.alt, node.getAttribute("aria-label"), node.title])
                .filter(value => value && value.length < 18).slice(0, 12);
            const context = [time, (row.innerText || row.textContent || "").slice(0, 900), ...markers].join("\n");
            rows.push({href, title, context, heading});
            if (rows.length >= 1500) break;
        }
        return JSON.stringify(rows);
    })()
    """#
}

private struct GiriScheduleWebPage: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// 一覧だけを自動で解析し、詳細は選んだ会のページだけを読む。
struct GiriScheduleImport: View {
    @EnvironmentObject private var store: GiriStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var reader = GiriScheduleReader()
    @State private var draft: GiriEventPageDraft?
    @State private var detailTask: Task<Void, Never>?
    @State private var selected: String?
    @State private var failure: String?
    let source: GiriScheduleSource
    let isLive: Bool
    let makeDraft: (String, GiriWebDocument) -> GiriEventPageDraft
    let onApply: (GiriEventPageDraft, Bool) -> Void

    private var registered: Set<String> {
        Set(store.events.flatMap { [$0.siteUrl, $0.participantSync?.url ?? ""] }
            .compactMap { giriEventPageURL(from: $0) }.map(giriScheduleKey))
    }

    var body: some View {
        Group {
            if let draft {
                GiriEventPageReview(draft: draft, onCancel: { self.draft = nil }, onApply: onApply)
            } else {
                page
                    .navigationTitle("参加予定・履歴").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                    }
                    .onAppear { if reader.origin == nil { reader.open(source.url) } }
            }
        }
        .giriNavigationBarStyle()
        .onDisappear { detailTask?.cancel(); reader.stop() }
    }

    private var page: some View {
        Form {
            Section {
                AppCardSectionTitle(title: source.url.host ?? "予定一覧", systemImage: "calendar", accentColor: AppSectionAccent.scan)
                    .listRowSeparator(.hidden)
                if reader.loading { ProgressView("予定を読み取り中") }
                if let message = failure ?? reader.error { Text(message).font(.subheadline).foregroundStyle(.secondary) }
                Button(reader.showsPage ? "元のページを閉じる" : "元のページで期間を切り替える") { reader.showsPage.toggle() }
                if reader.showsPage {
                    GiriScheduleWebPage(view: reader.view).frame(height: 340)
                    if let url = reader.currentURL, giriScheduleKey(url) != giriScheduleKey(source.url) {
                        let known = registered.contains(giriScheduleKey(url))
                        Button {
                            readDetail(GiriScheduleItem(url: url, title: "", date: nil, period: .unknown, status: .unknown))
                        } label: {
                            Label(known ? "この会は登録済みです" : "表示中のページを会の詳細として読む", systemImage: "calendar.badge.plus")
                        }.disabled(known || reader.loading || selected != nil)
                        if selected == giriScheduleKey(url) { ProgressView() }
                    }
                    Button("表示した一覧を読み取る", systemImage: "text.viewfinder") {
                        failure = nil
                        reader.read()
                    }.disabled(reader.loading)
                }
                Button("最初のページを再読み込み", systemImage: "arrow.clockwise") {
                    failure = nil
                    reader.open(source.url)
                }.disabled(reader.loading)
            }.appSectionCardStyle(accentColor: AppSectionAccent.scan)
            .disabled(selected != nil)
            if !reader.items.isEmpty && !reader.loading {
                Section {
                    Picker("期間", selection: $reader.period) {
                        ForEach(GiriSchedulePeriod.allCases, id: \.self) { period in
                            Text(period.rawValue).tag(period)
                        }
                    }.pickerStyle(.segmented).tint(AppSectionAccent.scan)
                    Text("会を選ぶと詳細を読み取ります。内容を確認して登録画面で保存してください。")
                        .font(.caption).foregroundStyle(.secondary)
                    let known = registered
                    let matches = reader.items.filter { $0.period == reader.period }
                    if matches.isEmpty { Text("このページに該当する予定がありません。").foregroundStyle(.secondary) }
                    ForEach(matches) { item in
                        eventRow(item, saved: known.contains(item.id))
                    }
                }.appSectionCardStyle(accentColor: AppSectionAccent.live)
            }
        }.appEditorFormStyle()
    }

    private func eventRow(_ item: GiriScheduleItem, saved: Bool) -> some View {
        Button { readDetail(item) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    HStack {
                        if let date = item.date { Text(GiriDateText.day(date, compact: true)) }
                        Text(saved ? "登録済み" : item.status.rawValue)
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected == item.id { ProgressView() }
                else if !saved { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(saved || selected != nil)
    }

    private func readDetail(_ item: GiriScheduleItem) {
        selected = item.id
        failure = nil
        detailTask = Task {
            defer { selected = nil }
            do {
                let document = try await GiriEventPageFetcher.document(for: item.url)
                guard !Task.isCancelled else { return }
                var value = makeDraft(item.url.absoluteString, document)
                guard value.hasBasicInfo || !value.participants.isEmpty else { throw GiriEventPageFetchError.noContent }
                if value.title.isEmpty { value.title = item.title }
                if value.date == nil { value.date = item.date }
                let status = giriScheduleStatus(for: value, hint: item.status, isSelf: store.preferences.isSelf)
                value.allowsScheduleReserve = isLive
                value.scheduleStatus = !isLive && status == .reserve ? .unknown : status
                if item.period == .past || value.participants.isEmpty || (value.date.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false) {
                    value.watchesParticipants = false
                }
                draft = value
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}
