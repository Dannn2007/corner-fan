import Cocoa
import WebKit

/// 「保持登录」网址的承载窗口。
///
/// **为什么必须由 CornerFan 自己承载**：Chrome 的 cookie 存在 Chrome 自己的 profile 里，
/// 第三方 App 既读不到也改不了 —— 想让某个站点"关掉浏览器也不用重新登录"，
/// 唯一可行的办法是让**本 App 自己**加载并一直持有那个页面：
/// 登录态就留在本 App 的 WebView 里，与 Chrome 开不开没有任何关系。
///
/// 三件事共同保证「点开就是已登录」：
/// 1. `WKWebsiteDataStore.default()` —— 持久化存储，cookie 落盘；
/// 2. 关窗只是 `orderOut`（保活），页面进程不销毁，会话 cookie 留在内存里；
/// 3. 把**会话 cookie**（没有过期时间的那些）改写为带 30 天过期时间的持久 cookie ——
///    否则 App 一退出，服务器下发的会话 cookie 就没了，下次还得重新登录。
///
/// 注意第 3 条会把"关掉即失效"的会话延长为 30 天，这是有安全含义的取舍，
/// 所以它只对**用户显式标记为「保持登录」的网址**生效，默认不开。
final class ResidentWeb: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static let shared = ResidentWeb()

    /// 常驻窗口列表变化（用于给扇面上的条目画"运行中"小点）
    var onLiveChange: (([String]) -> Void)?
    var keepSessions = true                            // 是否把会话 cookie 转成持久 cookie

    private struct Entry {
        let url: URL
        let window: NSWindow
        let webView: WKWebView
        var name: String
        var reallyClosing = false
    }

    private var entries: [String: Entry] = [:]         // key = absoluteString
    private var isTerminating = false
    private var restoreWork: DispatchWorkItem?

    private static let defaultsKey = "cornerFan.residentURLs"
    private static let inMemoryKey = "cornerFan.residentURLs.inmemory"

    var liveURLs: [String] { entries.keys.sorted() }

    // MARK: - 打开 / 关闭

    /// 打开（或把已存在的窗口提到最前）。`inMemory == false` 时不会在下次启动时自动恢复。
    @discardableResult
    func open(url raw: String, name: String?, inMemory: Bool = false, show: Bool = true) -> Bool {
        guard let u = URL(string: raw), let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            log("resident 拒绝非 http(s) 网址: \(raw)")
            return false
        }
        let key = u.absoluteString

        if let e = entries[key] {                          // 已经有了
            if show {
                e.window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                log("resident 已存在，抬到前台: \(key)")
            } else {
                log("resident 已存在，保持后台: \(key)")
            }
            return true
        }

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()                  // 持久化：cookie 落盘
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true

        let title = (name?.isEmpty == false) ? name! : Self.hostName(raw)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "\(title) — CornerFan"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = webView
        window.center()
        // 标签页式的窗口集合行为，别让它跟着别的东西乱跑
        window.collectionBehavior = [.fullScreenAuxiliary]

        entries[key] = Entry(url: u, window: window, webView: webView, name: title)
        if show {
            // 用户点的：显示出来（首次还要在里面登录）
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // 静默保活：**必须让窗口"上屏"，否则 WKWebView 不会加载**。
            // 实测：窗口完全不 order 时 didFinish 不触发、cookie 也不会写入 —— 那样"保持登录"就是假的。
            // 所以把它挪到屏幕外再 orderFront：既真正加载，又不会出现在用户眼前。
            let off = NSPoint(x: (NSScreen.main?.frame.maxX ?? 2400) + 3000, y: 0)
            window.setFrameOrigin(off)
            window.orderFront(nil)
        }
        webView.load(URLRequest(url: u))

        if inMemory { UserDefaults.standard.removeObject(forKey: Self.inMemoryKey) }
        persistList()
        notifyLive()
        log("resident 打开: \(key) name=\(title) show=\(show)")
        return true
    }

    /// 彻底关闭（销毁窗口与页面进程）
    func close(url raw: String) {
        guard let e = entries[raw] else { return }
        entries[raw]?.reallyClosing = true
        e.webView.stopLoading()
        e.window.close()
        entries.removeValue(forKey: raw)
        persistList()
        notifyLive()
        log("resident 关闭: \(raw) 剩余 \(entries.count)")
    }

    func closeAll() {
        for k in entries.keys { entries[k]?.reallyClosing = true; entries[k]?.window.close() }
        entries.removeAll()
        persistList()
        notifyLive()
        log("resident 全部关闭")
    }

    func isLive(_ raw: String) -> Bool { entries[raw] != nil }

    // MARK: - 窗口保活

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let (key, entry) = entries.first(where: { $0.value.window === sender }) else { return true }
        if entry.reallyClosing { return true }
        if NSEvent.modifierFlags.contains(.option) {        // ⌥ + 关闭 = 真关
            log("resident ⌥+关闭 → 真关: \(key)")
            return true
        }
        sender.orderOut(nil)                                 // 只隐藏：页面继续活着
        log("resident 窗口隐藏（保活）: \(key)")
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow,
              let (key, _) = entries.first(where: { $0.value.window === w }) else { return }
        entries.removeValue(forKey: key)
        // 【关键】App 正在退出时**不能**重写清单：否则退出瞬间所有窗口关闭 → 清单被清空 →
        // 下次启动什么都不恢复，"保持登录"直接失效。只有用户显式关窗才移除条目。
        if !isTerminating { persistList() }
        notifyLive()
        log("resident 窗口真关: \(key) 剩余 \(entries.count) terminating=\(isTerminating)")
    }

    /// App 即将退出：此时关窗只是进程收尾，不代表用户不要这些条目了
    func markTerminating() {
        isTerminating = true
        persistList()
    }

    // MARK: - 登录态

    /// 把**会话 cookie**（`expiresDate == nil`）改写为 30 天有效的持久 cookie。
    /// 只动会话 cookie，不碰那些本来就有过期时间的（免得把短期安全 cookie 也变得长寿）。
    func persistSessionCookies(reason: String) {
        guard keepSessions, !entries.isEmpty else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let session = cookies.filter { $0.expiresDate == nil }
            guard !session.isEmpty else {
                log("resident cookie(\(reason)): 共 \(cookies.count) 个，会话 cookie 0 个，无需处理")
                return
            }
            let deadline = Date().addingTimeInterval(30 * 24 * 3600)
            var fresh: [HTTPCookie] = []
            for c in session {
                guard var props = c.properties else { continue }
                // 【关键】会话 cookie 的 properties 里带 NSHTTPCookieDiscard = true，
                // 只加 expires 是不够的 —— discard 标记还在，WebKit 仍按"会话 cookie"对待
                // （实测：加了 expires 但读回来依然是"无过期"，且退出即丢）。必须把 discard 去掉。
                props.removeValue(forKey: .discard)
                props[.expires] = deadline
                if let f = HTTPCookie(properties: props) { fresh.append(f) }
            }
            var done = 0
            let group = DispatchGroup()
            for f in fresh {
                group.enter()
                store.setCookie(f) { done += 1; group.leave() }
            }
            group.notify(queue: .main) {
                log("resident cookie(\(reason)): 共 \(cookies.count) 个，会话 cookie \(session.count) 个 → 转为持久 \(done) 个")
            }
        }
    }

    /// 仅 QA：列出存储里当前所有 cookie（用来验证"重启后还在"）
    func dumpCookies(tag: String, completion: @escaping () -> Void = {}) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for c in cookies {
                let exp = c.expiresDate.map { ISO8601DateFormatter().string(from: $0) } ?? "会话(无过期)"
                log("QA cookie[\(tag)] \(c.domain) \(c.name)=\(c.value.prefix(12))… 过期=\(exp)")
            }
            log("QA cookie[\(tag)] 共 \(cookies.count) 个")
            completion()
        }
    }

    /// 仅 QA：删掉指定 host 的 cookie（测试收尾用）
    func deleteCookies(matchingHost host: String, completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            let hit = cookies.filter { $0.domain.contains(host) }
            let group = DispatchGroup()
            for c in hit { group.enter(); store.delete(c) { group.leave() } }
            group.notify(queue: .main) {
                log("QA cookie 清理 \(host): \(hit.count) 个")
                completion()
            }
        }
    }

    // MARK: - 启动恢复

    /// 上次标记为「保持登录」的网址，在后台重新挂上（不抢焦点）。
    func restoreAtLaunch() {
        let list = (UserDefaults.standard.array(forKey: Self.defaultsKey) as? [String]) ?? []
        guard !list.isEmpty else { return }
        log("resident 启动恢复 \(list.count) 个: \(list.joined(separator: ", "))")
        // 延迟一点，等状态栏/面板都就绪，也避免和启动动画抢资源
        let work = DispatchWorkItem { [weak self] in
            for raw in list { self?.open(url: raw, name: nil, inMemory: false, show: false) }
            // 页面加载完再把 cookie 保活跑一遍
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self?.persistSessionCookies(reason: "启动恢复后") }
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let (key, entry) = entries.first(where: { $0.value.webView === webView }) else { return }
        let title = webView.title ?? ""
        if !title.isEmpty, title != entry.name {
            entries[key]?.name = title
            entry.window.title = "\(title) — CornerFan"   // 只改窗口标题，不动扇面上的条目名
        }
        log("resident 加载完成: \(key) title=\(title.prefix(40))")
        persistSessionCookies(reason: "didFinish")
        // 登录常常是异步的（OAuth 跳转后再写 cookie），再补两次
        for delay in [4.0, 12.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.persistSessionCookies(reason: "didFinish+\(Int(delay))s")
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let (key, _) = entries.first(where: { $0.value.webView === webView }) else { return }
        log("resident 加载失败: \(key) \(error.localizedDescription)")
    }

    // MARK: - 工具

    private func persistList() {
        let list = entries.keys.sorted()
        UserDefaults.standard.set(list, forKey: Self.defaultsKey)
    }

    private func notifyLive() { onLiveChange?(liveURLs) }

    static func hostName(_ raw: String) -> String {
        guard let h = URL(string: raw)?.host else { return raw }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}
