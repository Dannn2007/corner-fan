import Cocoa

/// 一次拖拽到底带来了什么
enum DragPayload: Equatable {
    case file(URL)                  // 访达拖来的文件 / 文件夹 / .app
    case web(URL, name: String?)    // 浏览器拖来的链接（name = 链接文字，可能为 nil）

    var debugLabel: String {
        switch self {
        case .file(let u): return "file(\(u.path))"
        case .web(let u, let n): return "web(\(u.absoluteString), name: \(n ?? "-"))"
        }
    }
}

/// 统一解析拖拽剪贴板。
///
/// **为什么必须支持三种类型**：浏览器把链接拖出窗口时，剪贴板里**没有 file URL**，
/// 写的是 `public.url`（Chrome / Safari）、`text/uri-list` + `text/plain`（Firefox）。
/// 旧实现用 `urlReadingFileURLsOnly: true` 读文件、只注册 `.fileURL`，两种情况都拿到 nil，
/// 于是 `performDragOperation` 返回 false，系统静默丢弃这次拖拽 —— 表现就是「拖链接进去没反应」。
///
/// 反过来，只注册 `.URL` 也不够：AppKit 在拖拽进入时先按**已注册类型**筛选目标视图，
/// 类型没注册的话连 `draggingEntered` 都不会被调用，所以三种类型全都要注册。
enum DragReader {
    static let urlName = NSPasteboard.PasteboardType("public.url-name")      // 链接文字
    static let uriList = NSPasteboard.PasteboardType("text/uri-list")        // Firefox / RFC 2483
    static let utf8Text = NSPasteboard.PasteboardType("public.utf8-plain-text")
    /// Chrome 复制**页面**（不是链接）时，页面地址只写在这个私有类型里；
    /// 此时剪贴板里**没有 `public.url`**，纯文本是正文而不是网址 ——
    /// 实测类型：public.html｜Apple HTML pasteboard type｜public.utf8-plain-text｜
    ///          NSStringPboardType｜org.chromium.internal.source-rfh-token｜org.chromium.source-url
    static let chromiumSourceURL = NSPasteboard.PasteboardType("org.chromium.source-url")
    /// Firefox 复制链接：UTF-16LE 的 "url\ntitle" 两行
    static let mozURL = NSPasteboard.PasteboardType("text/x-moz-url")

    static var acceptedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, urlName, uriList, utf8Text, .string, chromiumSourceURL, mozURL]
    }

    static func describe(_ pb: NSPasteboard) -> String {
        (pb.types ?? []).map { $0.rawValue }.joined(separator: "｜")
    }

    static func payload(from sender: NSDraggingInfo) -> DragPayload? {
        payload(from: sender.draggingPasteboard)
    }

    static func payload(from pb: NSPasteboard) -> DragPayload? {
        // ① 文件优先：Finder 拖文件时也会附带文本表示（文件名），顺序不能反，否则文件会被当成网址
        if let u = (pb.readObjects(forClasses: [NSURL.self],
                                   options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            return .file(u)
        }
        // ② 链接
        if let u = webURL(pb) {
            let raw = pb.string(forType: urlName)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .web(u, name: (raw?.isEmpty == false) ? raw : nil)
        }
        return nil
    }

    /// 依次尝试：
    /// `public.url` → Chrome 的 `org.chromium.source-url` → Firefox 的 `text/x-moz-url`
    /// → NSURL 对象 → `text/uri-list` / 纯文本（先整行判定，再从文本里**抓第一个 http(s) 网址**）
    static func webURL(_ pb: NSPasteboard) -> URL? {
        if let s = pb.string(forType: .URL), let u = normalized(s) { return u }
        // Chrome 复制页面：正文在纯文本里，页面地址在这里
        if let s = pb.string(forType: chromiumSourceURL)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let u = normalized(s) { return u }
        // Firefox：UTF-16LE 的 "url\ntitle"
        if let data = pb.data(forType: mozURL) { 
            for enc in [String.Encoding.utf16LittleEndian, .utf8] {
                if let s = String(data: data, encoding: enc), let u = firefoxURL(s) { return u }
            }
        }
        if let objs = pb.readObjects(forClasses: [NSURL.self]) as? [URL] {
            for u in objs where isWeb(u) { return u }
        }
        for t in [uriList, utf8Text, NSPasteboard.PasteboardType.string] {
            guard let s = pb.string(forType: t) else { continue }
            for line in s.split(separator: "\n") {
                if let u = normalized(String(line)) { return u }
            }
            // 整段文本（例如「看看这个 https://… 不错」）→ 抓第一个网址
            if let u = firstURL(in: s) { return u }
        }
        return nil
    }

    /// Firefox 的 text/x-moz-url 第一行是网址，第二行是标题
    private static func firefoxURL(_ s: String) -> URL? {
        for line in s.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            if let u = normalized(String(line)) { return u }
        }
        return nil
    }

    /// 从一段文本里抓第一个 http(s) 网址（正文里夹着链接时用）。
    /// 字符类要**排除中日韩标点**，否则「…/news，谢谢。」会把中文一起吞进网址里；
    /// 同时保留非 ASCII（中文域名 https://例子.测试/路径 才能整段匹配）。
    static func firstURL(in text: String) -> URL? {
        let cjkStop = "，。、；：！？（）【】「」『』《》〈〉　"
        let pattern = "https?://[^\\s\"'“”<>\\\\^`{|}" + cjkStop + "]+"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var raw = ns.substring(with: m.range)
        // 去掉句尾标点：句点、逗号、分号、右括号、引号
        while let last = raw.last, ".,;:!?）)】」』”\"'".contains(last) { raw.removeLast() }
        return normalized(raw)
    }

    static func isWeb(_ u: URL) -> Bool {
        guard let s = u.scheme?.lowercased() else { return false }
        return s == "http" || s == "https"
    }

    /// text/uri-list 里 `#` 开头是注释行；有些源只给 "example.com/x"，补上 scheme 再试。
    /// 补 scheme 这一步必须严格：否则一个纯文本的本地路径会被改写成 https:///绝对路径，
    /// "mailto:a@b.com" 会变成 https://mailto:a@b.com —— 垃圾条目比拒绝更糟。
    static func normalized(_ raw: String) -> URL? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.hasPrefix("#"), !t.hasPrefix("/"), !t.hasPrefix("~") else { return nil }

        if let u = URL(string: t), isWeb(u), (u.host?.isEmpty == false || hasNonASCII(t)) {
            return u
        }

        // 补 scheme 前：不能已带别的 scheme、不能有空格/@，冒号前的主机部分必须长得像域名
        guard !hasScheme(t), !t.contains(" "), !t.contains("@") else { return nil }
        let host = t.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        guard looksLikeHost(host), !looksLikeFileName(t) else { return nil }
        guard let u = URL(string: "https://" + t), isWeb(u) else { return nil }
        return u
    }

    /// "a.txt" / "report.pdf" 与 "example.com" 的形态完全一样，只能靠扩展名挡掉。
    private static let fileExts: Set<String> = [
        "txt", "md", "rtf", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages",
        "numbers", "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "mp3", "wav", "mp4", "mov",
        "zip", "tar", "gz", "dmg", "pkg", "app", "swift", "py", "js", "ts", "json", "yaml", "yml",
        "html", "htm", "css", "sh", "csv", "log", "lock", "plist", "xcodeproj", "rtfd", "bin",
    ]

    private static func looksLikeFileName(_ s: String) -> Bool {
        guard !s.contains("/") else { return false }         // 带路径的交给 looksLikeHost 判断
        guard let ext = s.split(separator: ".").last.map({ String($0).lowercased() }) else { return false }
        return fileExts.contains(ext)
    }

    /// "mailto:a@b.com" / "javascript:void(0)" 这类不能当网址
    private static func hasScheme(_ s: String) -> Bool {
        guard let i = s.firstIndex(of: ":"), i != s.startIndex else { return false }
        let head = s[s.startIndex..<i]
        guard head.first?.isLetter == true else { return false }
        return head.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }
    }

    private static func hasNonASCII(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.value > 127 }
    }

    /// 形如 a.b / sub.a.co.uk，可带数字端口；顶级标签至少 2 位纯字母
    private static func looksLikeHost(_ h: String) -> Bool {
        guard !h.isEmpty else { return false }
        let parts = h.split(separator: ":", maxSplits: 1).map(String.init)
        guard let name = parts.first, !name.isEmpty else { return false }
        if parts.count == 2, Int(parts[1]) == nil { return false }        // host:port 的端口必须是数字
        let labels = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        guard labels.allSatisfy({ $0.allSatisfy { c in c.isLetter || c.isNumber || c == "-" } }) else { return false }
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return false }
        return true
    }
}
