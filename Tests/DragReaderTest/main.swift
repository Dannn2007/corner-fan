import Cocoa

// DragReader 的行为验证：用合成 NSPasteboard 模拟各家浏览器/访达写出的剪贴板
// 编译：swiftc DragReader.swift dragtest.swift -o dragtest

var pass = 0, fail = 0

func fresh() -> NSPasteboard {
    let pb = NSPasteboard(name: NSPasteboard.Name("com.cornerfan.dragtest.\(UUID().uuidString)"))
    pb.clearContents()
    return pb
}

func expect(_ title: String, _ got: DragPayload?, _ want: DragPayload) {
    if got == want {
        pass += 1
        print("  ✅ \(title) → \(got!.debugLabel)")
    } else {
        fail += 1
        print("  ❌ \(title)\n       期望 \(want.debugLabel)\n       实得 \(got?.debugLabel ?? "nil")")
    }
}

func expectNil(_ title: String, _ got: DragPayload?) {
    if got == nil { pass += 1; print("  ✅ \(title) → nil（正确拒绝）") }
    else { fail += 1; print("  ❌ \(title) → 期望 nil，实得 \(got!.debugLabel)") }
}

let U = "https://www.example.com/a?b=1"

print("— 注册类型 —")
let want: Set<String> = ["public.file-url", "public.url", "public.url-name", "text/uri-list",
                         "public.utf8-plain-text", "public.utf8-plain-text", "NSStringPboardType"]
_ = want
let types = Set(DragReader.acceptedTypes.map { $0.rawValue })
for t in ["public.file-url", "public.url", "public.url-name", "text/uri-list", "public.utf8-plain-text"] {
    if types.contains(t) { pass += 1; print("  ✅ 已注册 \(t)") }
    else { fail += 1; print("  ❌ 漏注册 \(t)") }
}

print("— 浏览器拖链接 —")

// Chrome / Edge：public.url + public.url-name + text/uri-list + text/plain
do {
    let pb = fresh()
    pb.setString(U, forType: .URL)
    pb.setString("Example Domain", forType: DragReader.urlName)
    pb.setString(U, forType: DragReader.uriList)
    pb.setString(U, forType: DragReader.utf8Text)
    pb.setString(U, forType: .string)
    print("   types = \(DragReader.describe(pb))")
    expect("Chrome 链接（带链接文字）", DragReader.payload(from: pb), .web(URL(string: U)!, name: "Example Domain"))
}

// Safari：只有 public.url
do {
    let pb = fresh()
    pb.setString(U, forType: .URL)
    expect("Safari 链接（仅 public.url）", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

// Firefox：text/uri-list + text/plain，无 public.url
do {
    let pb = fresh()
    pb.setString(U + "\n", forType: DragReader.uriList)
    pb.setString(U, forType: .string)
    expect("Firefox 链接（仅 text/uri-list）", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

// uri-list 带注释行
do {
    let pb = fresh()
    pb.setString("# pulled from page\n\(U)\n", forType: DragReader.uriList)
    expect("uri-list 含 # 注释行", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

// 只给裸域名
do {
    let pb = fresh()
    pb.setString("example.com/path", forType: .string)
    expect("裸域名补 scheme", DragReader.payload(from: pb), .web(URL(string: "https://example.com/path")!, name: nil))
}

// ── 以下 4 条来自用户真实报障：Chrome 里「复制网页」后粘贴不进来 ──────────────
// 实测剪贴板类型（用户日志原样）：
//   public.html｜Apple HTML pasteboard type｜public.utf8-plain-text｜NSStringPboardType｜
//   org.chromium.internal.source-rfh-token｜org.chromium.source-url
// 关键：**没有 public.url**，纯文本是正文而不是网址 → 旧实现必然拿不到东西。
print("— Chrome 复制网页（无 public.url）—")

do {
    let pb = fresh()
    pb.setString("<html><body>Some article body</body></html>", forType: NSPasteboard.PasteboardType("public.html"))
    pb.setString("<html><body>Some article body</body></html>", forType: NSPasteboard.PasteboardType("Apple HTML pasteboard type"))
    pb.setString("Some article body without any link in it", forType: DragReader.utf8Text)
    pb.setString("Some article body without any link in it", forType: NSPasteboard.PasteboardType("NSStringPboardType"))
    pb.setString("a-token", forType: NSPasteboard.PasteboardType("org.chromium.internal.source-rfh-token"))
    pb.setString(U, forType: DragReader.chromiumSourceURL)
    print("   types = \(DragReader.describe(pb))")
    expect("Chrome 复制网页 → 取 org.chromium.source-url", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

do {
    let pb = fresh()   // Chrome「复制链接地址」：public.url + source-url 都会写
    pb.setString(U, forType: .URL)
    pb.setString(U, forType: DragReader.chromiumSourceURL)
    expect("Chrome 复制链接地址", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

do {
    let pb = fresh()   // 正文里夹着链接：source-url 缺失时靠文本抓取兜底
    pb.setString("正文第一段，参考 https://example.com/news 了解详情。", forType: DragReader.utf8Text)
    expect("正文夹链接（无 source-url）", DragReader.payload(from: pb), .web(URL(string: "https://example.com/news")!, name: nil))
}

do {
    let pb = fresh()   // Firefox：text/x-moz-url 是 UTF-16LE 的 "url\ntitle"
    let data = "\(U)\nExample Domain".data(using: .utf16LittleEndian)!
    pb.setData(data, forType: DragReader.mozURL)
    expect("Firefox text/x-moz-url", DragReader.payload(from: pb), .web(URL(string: U)!, name: nil))
}

do {
    let pb = fresh()   // 句尾中文标点不能吃进网址里
    pb.setString("参见 https://example.com/news，谢谢。", forType: DragReader.utf8Text)
    expect("中文标点收尾", DragReader.payload(from: pb), .web(URL(string: "https://example.com/news")!, name: nil))
}

print("— 访达拖文件（不能被当成网址）—")

do {
    let pb = fresh()
    pb.writeObjects([URL(fileURLWithPath: "/Users/someone/Desktop/report.pdf") as NSURL])
    pb.setString("report.pdf", forType: DragReader.utf8Text)
    print("   types = \(DragReader.describe(pb))")
    expect("pdf 文件", DragReader.payload(from: pb), .file(URL(fileURLWithPath: "/Users/someone/Desktop/report.pdf")))
}

do {
    let pb = fresh()
    pb.writeObjects([URL(fileURLWithPath: "/Applications/Visual Studio Code.app") as NSURL])
    expect(".app bundle", DragReader.payload(from: pb),
           .file(URL(fileURLWithPath: "/Applications/Visual Studio Code.app")))
}

print("— 必须拒绝的 —")

do {
    let pb = fresh()
    pb.setString("hello world", forType: .string)
    expectNil("普通文本", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("/Users/someone/notes.txt", forType: .string)
    expectNil("纯文本路径", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("mailto:a@b.com", forType: .URL)
    expectNil("非 http scheme", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("javascript:void(0)", forType: .URL)
    expectNil("javascript: 伪协议", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("a.txt", forType: .string)
    expectNil("单个文件名（无域名）", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("Users/someone/Desktop/notes.txt", forType: .string)
    expectNil("相对路径", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("Claude 3.5 发布了，详情见 https://example.com/news", forType: .string)
    expect("整句文本里夹着链接 → 抓出网址",
           DragReader.payload(from: pb), .web(URL(string: "https://example.com/news")!, name: nil))
}
do {
    let pb = fresh()
    pb.setString("localhost:8080/admin", forType: .string)
    expectNil("localhost 不补 scheme（无 TLD）", DragReader.payload(from: pb))
}
do {
    let pb = fresh()
    pb.setString("https://例子.测试/路径", forType: .URL)
    expect("中文域名", DragReader.payload(from: pb), .web(URL(string: "https://例子.测试/路径")!, name: nil))
}
do {
    let pb = fresh()
    expectNil("空剪贴板", DragReader.payload(from: pb))
}

print("\n通过 \(pass) / 失败 \(fail)")
exit(fail == 0 ? 0 : 1)
