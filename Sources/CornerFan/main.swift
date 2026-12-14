import Cocoa
import WebKit

// MARK: - 悬浮面板

final class FanPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - WebView：原生拦截拖入，文件拿真实路径、链接拿 URL

final class FanWebView: WKWebView {
    var onNativeDrag: ((NSPoint) -> Void)?
    var onNativeDrop: ((NSPoint, DragPayload) -> Void)?
    var onDragState: ((Bool) -> Void)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard DragReader.payload(from: sender) != nil else { return [] }
        log("drag entered types=\(DragReader.describe(sender.draggingPasteboard))")
        onDragState?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard DragReader.payload(from: sender) != nil, let p = pagePoint(sender) else { return [] }
        onNativeDrag?(p)                       // 链接与文件都实时高亮目标圈
        return .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        DragReader.payload(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = DragReader.payload(from: sender), let p = pagePoint(sender) else {
            log("drop(in webview) REJECTED")
            return false
        }
        log("drop(in webview) point=\(p)")
        onNativeDrop?(p, payload)
        onDragState?(false)
        return true
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onDragState?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onDragState?(false) }

    /// 窗口坐标 → 网页坐标（y 向下）。
    ///
    /// **WKWebView 是 flipped 视图**（`isFlipped == true`，原点在左上、y 向下），
    /// 所以 `convert(_:from: nil)` 出来的 y **已经是网页方向，不能再翻一次**；
    /// 而容器兜底视图是普通 NSView（未 flipped，原点在左下）→ 必须翻。
    /// 用 `isFlipped` 判断，两种视图都对；硬编码任何一种都会让落点镜像到扇面的另一半。
    func pagePoint(fromWindow p: NSPoint) -> NSPoint {
        let v = convert(p, from: nil)
        return isFlipped ? v : NSPoint(x: v.x, y: bounds.height - v.y)
    }

    private func pagePoint(_ sender: NSDraggingInfo) -> NSPoint? {
        guard window != nil else { return nil }
        return pagePoint(fromWindow: sender.draggingLocation)
    }

    /// 判断落点是否为目录（含 .app bundle，交由 JS 侧按后缀继续区分 App/文件夹）。
    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
}

// MARK: - 拖放兜底容器：WebView 不接的拖拽（尤其是浏览器链接）由容器接管

final class DropHostView: NSView {
    var onDrop: ((NSPoint, DragPayload) -> Void)?
    var onDragState: ((Bool) -> Void)?
    var onDragMove: ((NSPoint) -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(DragReader.acceptedTypes)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 统一换算：window 坐标 → 本视图坐标 → 网页坐标（y 向下）。
    /// 本视图是普通 NSView（未 flipped），所以要翻；写成靠 isFlipped 判断，
    /// 保证和 FanWebView 的换算结果**完全一致**（两条路径都会用到同一个落点）。
    private func pagePoint(_ s: NSDraggingInfo) -> NSPoint {
        let v = convert(s.draggingLocation, from: nil)
        return isFlipped ? v : NSPoint(x: v.x, y: bounds.height - v.y)
    }

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        guard DragReader.payload(from: s) != nil else { return [] }
        log("drag entered (host) types=\(DragReader.describe(s.draggingPasteboard))")
        onDragState?(true)
        return .copy
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        guard DragReader.payload(from: s) != nil else { return [] }
        onDragState?(true)
        onDragMove?(pagePoint(s))
        return .copy
    }
    override func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool {
        DragReader.payload(from: s) != nil
    }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let payload = DragReader.payload(from: s) else {
            log("drop(host) REJECTED")
            return false
        }
        let p = pagePoint(s)
        log("drop(host) point=\(p)")
        onDrop?(p, payload)
        onDragState?(false)
        return true
    }
    override func draggingExited(_ s: NSDraggingInfo?) { onDragState?(false) }
    override func draggingEnded(_ s: NSDraggingInfo) { onDragState?(false) }
}

// MARK: - 诊断日志

func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/CornerFan.log")
    if let d = line.data(using: .utf8) {
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            try? fh.write(contentsOf: d)
            try? fh.close()
        } else {
            try? d.write(to: URL(fileURLWithPath: path))
        }
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    // 四层扇面：90° 象限，外圈半径 356，名称条半径 382（外沿 402）
    static let fanSide: CGFloat = 420    // 非编辑：扇形（半径 356）+ 外部弧形名称条（半径 402）
    static let editSide: CGFloat = 480   // 编辑：额外容纳设置弧环（半径 436）
    static let plusSize: CGFloat = 36
    static let plusIdle = NSColor(srgbRed: 74/255, green: 144/255, blue: 255/255, alpha: 0.14)
    static let plusActive = NSColor(srgbRed: 74/255, green: 144/255, blue: 255/255, alpha: 0.28)

    /// + 按钮：直径 36、圆心距角落 30pt（半径 18 → 最远 60.4 < 扇面中心缺口 66），不压扇形
    private func plusButtonFrame(for side: CGFloat) -> NSRect {
        let r: CGFloat = 30, sz = Self.plusSize
        return NSRect(x: side - r - sz / 2, y: r - sz / 2, width: sz, height: sz)
    }

    /// 取文件/App 的系统图标并**真正重绘**到 96px 位图，返回 PNG dataURL。
    /// 注意：`NSImage.size = 96` 只改显示尺寸，`tiffRepresentation` 仍会导出 512/1024 的原始位图
    /// （实测一张 ~2MB，base64 后 2.6MB，塞进 JS 调用会失败 → 图标永远不出现）。
    static func iconDataURL(for path: String, pixels: Int = 96) -> String? {
        let src = NSWorkspace.shared.icon(forFile: path)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
                 from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]),
              png.count < 300_000 else { return nil }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    /// 用两条圆角矩形拼出「+」，作为按钮的子 layer（几何完全可控）
    private func installPlusGlyph() {
        let sz = Self.plusSize, c = sz / 2
        let arm: CGFloat = 7.5, thick: CGFloat = 1.8     // 与页面统一：长 15 / 粗 1.8
        let g = CAShapeLayer()
        g.frame = NSRect(x: 0, y: 0, width: sz, height: sz)
        g.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        g.position = CGPoint(x: c, y: c)
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: c - arm, y: c - thick / 2, width: arm * 2, height: thick),
                            cornerWidth: thick / 2, cornerHeight: thick / 2)
        path.addRoundedRect(in: CGRect(x: c - thick / 2, y: c - arm, width: thick, height: arm * 2),
                            cornerWidth: thick / 2, cornerHeight: thick / 2)
        g.path = path
        g.fillColor = NSColor.systemBlue.cgColor
        plusButton.layer?.addSublayer(g)
        plusGlyph = g
    }

    /// 编辑态：淡蓝圆底 + 加号旋转 45°（视觉上变成 ×），带弹性动画
    private func refreshPlusButton(animated: Bool = true) {
        guard let layer = plusButton?.layer, let glyph = plusGlyph else { return }
        layer.cornerRadius = Self.plusSize / 2

        let targetColor = (editModeOn ? Self.plusActive : Self.plusIdle).cgColor
        glyph.fillColor = NSColor.systemBlue.cgColor
        let targetAngle: CGFloat = editModeOn ? .pi / 4 : 0
        let fromAngle = (glyph.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat)
            ?? (targetAngle == 0 ? .pi / 4 : 0)

        // 位置：按钮 frame 跟随面板当前实际宽度（面板缩小是延迟的）
        let w = panel?.frame.width ?? side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plusButton.frame = plusButtonFrame(for: w)
        layer.backgroundColor = targetColor
        glyph.position = CGPoint(x: Self.plusSize / 2, y: Self.plusSize / 2)
        CATransaction.commit()

        guard animated else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            glyph.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
            glyph.backgroundColor = nil
            CATransaction.commit()
            return
        }

        let rot = CABasicAnimation(keyPath: "transform.rotation.z")
        rot.fromValue = fromAngle
        rot.toValue = targetAngle
        rot.duration = 0.34
        rot.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 1.45, 0.32, 1)
        rot.fillMode = .backwards
        let bg = CABasicAnimation(keyPath: "backgroundColor")
        bg.fromValue = layer.presentation()?.backgroundColor ?? targetColor
        bg.toValue = targetColor
        bg.duration = 0.22
        glyph.transform = CATransform3DMakeRotation(targetAngle, 0, 0, 1)
        glyph.add(rot, forKey: "plusRotate")
        layer.add(bg, forKey: "plusBg")
    }
    var side: CGFloat { editModeOn ? Self.editSide : Self.fanSide }
    var panel: FanPanel!
    var webView: FanWebView!
    var hideWork: DispatchWorkItem?
    var editModeOn = false   // JS 侧 + 按钮同步：编辑模式下面板保持常显
    var lastDragEventAt = Date.distantPast   // 最近一次拖拽事件时间
    var isDragging: Bool { Date().timeIntervalSince(lastDragEventAt) < 0.8 }
    var statusItem: NSStatusItem!
    var plusButton: NSButton!
    var plusGlyph: CAShapeLayer!       // 用 CAShapeLayer 画 +，旋转由它承担（避免 NSView layer.transform 位移）
    var fanOpacity: Double {
        get { UserDefaults.standard.object(forKey: "fanOpacity") as? Double ?? 0.45 }
        set { UserDefaults.standard.set(newValue, forKey: "fanOpacity") }
    }
    var hideDelay: Double {
        get { UserDefaults.standard.object(forKey: "hideDelay") as? Double ?? 0.6 }
        set { UserDefaults.standard.set(newValue, forKey: "hideDelay") }
    }
    var lastDropAt = Date.distantPast   // 去重：WebView 与容器两条路径只处理一次
    var lastBeat = Date.distantPast    // 心跳节流
    var needsShrinkAfterHide = false    // 收起动画结束后再缩面板
    var inputOpen = false               // 页内输入框开着：不自动收起、也不点击穿透
    var lastFocusNudge = Date.distantPast
    var focusNudges = 0                  // 焦点守护重试次数（上限防死循环）
    var accessoryRestore: DispatchWorkItem?
    var pasteboardOverride: NSPasteboard?   // 仅 QA：⌘V 从命名剪贴板取内容
    var snapping = false                 // QA 截图模式：禁止自动收起（否则非编辑态会被收走）

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "bridge")

        webView = FanWebView(frame: NSRect(x: 0, y: 0, width: Self.fanSide, height: Self.fanSide),
                             configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.registerForDraggedTypes(DragReader.acceptedTypes)
        webView.navigationDelegate = self
        webView.onDragState = { [weak self] on in
            guard let self else { return }
            self.lastDragEventAt = on ? Date() : .distantPast
            // 拖拽进入瞬间必须可直接接收，否则系统会把落点判给下层窗口
            if on { self.panel?.ignoresMouseEvents = false }
            else { self.callJS(Bridge.clearDragMessage()) }   // 结束/取消 → 清高亮
        }
        webView.onNativeDrag = { [weak self] p in
            self?.lastDragEventAt = Date()          // 拖拽移动中：持续刷新
            self?.callJS(Bridge.dragMessage(x: p.x, y: p.y))
        }
        webView.onNativeDrop = { [weak self] p, payload in
            self?.handleDrop(point: p, payload: payload)
        }

        // 关键：去掉 .nonactivatingPanel —— 非激活面板里的 WKWebView 收不到鼠标事件
        panel = FanPanel(contentRect: NSRect(x: 0, y: 0, width: Self.fanSide, height: Self.fanSide),
                         styleMask: [.titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        // 用容器视图承载 WebView：同时作为拖放兜底目标
        let container = DropHostView(frame: NSRect(x: 0, y: 0, width: Self.fanSide, height: Self.fanSide))
        container.wantsLayer = true
        container.addSubview(webView)
        container.onDragState = { [weak self] on in
            guard let self else { return }
            self.lastDragEventAt = on ? Date() : .distantPast
            if on { self.panel?.ignoresMouseEvents = false }
            else { self.callJS(Bridge.clearDragMessage()) }
        }
        container.onDragMove = { [weak self] p in
            self?.lastDragEventAt = Date()
            self?.callJS(Bridge.dragMessage(x: p.x, y: p.y))    // 兜底路径也要高亮目标圈
        }
        container.onDrop = { [weak self] p, payload in self?.handleDrop(point: p, payload: payload) }

        panel.contentView = container
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(b)?.isHidden = true
        }

        // 原生 + 按钮：不依赖 WebView 是否收得到鼠标事件
        plusButton = NSButton(frame: plusButtonFrame(for: Self.fanSide))
        plusButton.title = ""
        plusButton.isBordered = false
        plusButton.bezelStyle = .shadowlessSquare
        plusButton.focusRingType = .none        // 关掉虚线焦点框
        plusButton.wantsLayer = true
        plusButton.layer?.backgroundColor = NSColor.clear.cgColor
        plusButton.layer?.cornerRadius = Self.plusSize / 2
        plusButton.layer?.backgroundColor = Self.plusIdle.cgColor
        installPlusGlyph()
        plusButton.target = self
        plusButton.action = #selector(toggleEdit(_:))
        container.addSubview(plusButton)

        setupStatusItem()
        log("appDidFinishLaunching")

        if let html = Bundle.main.path(forResource: "corner-fan-app", ofType: "html") {
            webView.loadFileURL(URL(fileURLWithPath: html),
                                allowingReadAccessTo: URL(fileURLWithPath: (html as NSString).deletingLastPathComponent))
        } else if let html = Bundle.main.path(forResource: "corner-fan-app", ofType: "html",
                                              inDirectory: nil) {
            webView.loadFileURL(URL(fileURLWithPath: html), allowingReadAccessTo: URL(fileURLWithPath: "/"))
        }

        // 「保持登录」网址：本 App 自己承载 + 保活。Chrome 的 cookie 我们碰不到，
        // 想让某个站点"关了浏览器也不用重新登录"，只能由本 App 持有那个页面。
        ResidentWeb.shared.onLiveChange = { [weak self] urls in
            self?.callJS(Bridge.liveURLsMessage(urls))
            log("live sessions = \(urls.count)")
        }
        ResidentWeb.shared.restoreAtLaunch()

        runFakeDropIfRequested()
        runInputSmokeTestIfRequested()
        runClipboardSmokeTestIfRequested()
        runDefaultBrowserCheckIfRequested()
        runDragHighlightSmokeTestIfRequested()
        runSnapIfRequested()
        runStyleProbeIfRequested()
        runPasteSmokeTestIfRequested()
        runSessionSmokeTestIfRequested()

        // 热角轮询（无权限要求）
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.pollMouse()
        }
        // Esc 收起（仅面板可见时拦截，避免吞掉其它场景的 Esc）
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 53, self.panel.isVisible, !self.inputOpen {
                self.panel.orderOut(nil)
                self.callJS("hideFanNative && hideFanNative()")
                return nil
            }
            // 输入框开着时，编辑快捷键**自己实现**：
            // 本 App 是 LSUIElement，没有主菜单 → ⌘V/⌘C/⌘A 没有 key equivalent 去路由，
            // WebView 里那个 <input> 就永远收不到粘贴命令（用户报障：没法复制粘贴网页进来）。
            // 本地监视器在事件派发**之前**执行，所以这里消费掉就完全可控，也不依赖 WebKit 的行为。
            if self.inputOpen, e.modifierFlags.contains(.command),
               let k = e.charactersIgnoringModifiers?.lowercased() {
                switch k {
                case "v": self.pasteIntoAskBox(); return nil
                case "c": self.callJS("askCopy && askCopy()"); return nil
                case "x": self.callJS("askCut && askCut()"); return nil
                case "a": self.callJS("askSelectAll && askSelectAll()"); return nil
                case "z": self.callJS("askUndo && askUndo()"); return nil
                default: break
                }
            }
            return e
        }
        // 诊断：记录窗口是否真的收到鼠标按下
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            log("mouseDown loc=\(e.locationInWindow) keyWindow=\(NSApp.keyWindow == self?.panel)")
            return e
        }
    }

    // MARK: 菜单栏兜底入口
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "⌜"
        let menu = NSMenu()
        menu.addItem(withTitle: "显示扇面", action: #selector(showFromMenu(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "编辑模式（添加/移除链接）", action: #selector(toggleEdit(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "添加网址…", action: #selector(addURLFromMenu(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "关闭所有「保持登录」窗口", action: #selector(closeAllSessions(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 CornerFan", action: #selector(quit(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func addURLFromMenu(_ sender: Any?) {
        // 页内输入框画在面板上，面板不可见时就等于开在空气里 → 先把扇面唤出来
        if let sc = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main { show(on: sc) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.callJS("askURLAny && askURLAny()")
        }
    }

    /// 仅开发验证用：`CORNERFAN_FAKEDROP="x,y,url"`（x/y 传 -1 表示自动挑一个空圈并做往返换算校验）
    /// 用合成剪贴板跑一遍 DragReader → Bridge → JS 的完整落点链路，并把页面里的条目回读进日志。
    /// 注意：**必须走 `pagePoint(fromWindow:)` 这只真的换算函数**，否则测不到坐标翻转这类 bug。
    private func runFakeDropIfRequested() {
        guard let spec = ProcessInfo.processInfo.environment["CORNERFAN_FAKEDROP"], !spec.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            let parts = spec.split(separator: ",", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { log("QA fakedrop bad spec"); return }
            let x = Double(parts[0]) ?? -1, y = Double(parts[1]) ?? -1, url = parts[2]

            // ① 扇面锚在视口右下角 → 圆圈坐标随面板尺寸变化（正常 360 / 编辑 420），两种都要能测
            if ProcessInfo.processInfo.environment["CORNERFAN_FAKEEDIT"] == "1" {
                self.editModeOn = true
                self.applyLayout()
                self.callJS("toggleEditMode && toggleEditMode()")
            }
            // 展开扇面再量：收起态的 .slot 带 scale(.3)，getBoundingClientRect 会是缩放后的值
            self.callJS("showFan && showFan()")

            // ② 等尺寸切换与展开动画落地
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                log("QA isFlipped webView=\(self.webView.isFlipped) host=\(self.webView.superview?.isFlipped ?? false) "
                    + "bounds=\(self.webView.bounds.size) panelSide=\(Int(self.panel.frame.width)) edit=\(self.editModeOn)")
                if x >= 0, y >= 0 { self.performFakeDrop(pageX: x, pageY: y, url: url); return }
                self.fakeDropAtFirstEmptySlot(url: url)
            }
        }
    }

    /// 自动模式：取一个空圈中心的页面坐标 → 反推窗口坐标 → 再走真实换算回来（校验翻转方向）
    private func fakeDropAtFirstEmptySlot(url: String) {
        let js = """
        (()=>{const s=[...document.querySelectorAll('.slot')].find(e=>!e.classList.contains('filled'));
         if(!s)return ''; const r=s.getBoundingClientRect();
         return (r.left+r.width/2)+','+(r.top+r.height/2)+','+s.dataset.idx;})()
        """
        webView.evaluateJavaScript(js) { [weak self] r, _ in
            guard let self else { return }
            guard let s = r as? String, !s.isEmpty else { log("QA fakedrop: 没有空圈"); return }
            let f = s.split(separator: ",").map(String.init)
            let px = Double(f[0]) ?? 0, py = Double(f[1]) ?? 0
            let want = f.count > 2 ? f[2] : "?"
            let h = self.webView.bounds.height
            // 页面坐标 → 窗口坐标 → 再走真实换算回来，验证翻转方向对不对
            let back = self.webView.pagePoint(fromWindow: NSPoint(x: px, y: h - py))
            let exact = abs(back.x - px) < 0.01 && abs(back.y - py) < 0.01
            log("QA 往返换算 页面(\(px),\(py)) → 窗口(\(px),\(h - py)) → 页面(\(back.x),\(back.y)) "
                + "期望命中 \(want) 一致=\(exact ? "是" : "否")")
            self.performFakeDrop(pageX: back.x, pageY: back.y, url: url)
        }
    }

    private func performFakeDrop(pageX: Double, pageY: Double, url: String) {
        // 完全按 Chrome 拖链接的行为写剪贴板
        let pb = NSPasteboard(name: NSPasteboard.Name("cornerfan.fakedrop"))
        pb.clearContents()
        pb.setString(url, forType: .URL)
        pb.setString("QA Link", forType: DragReader.urlName)
        pb.setString(url, forType: DragReader.uriList)
        pb.setString(url, forType: DragReader.utf8Text)
        guard let payload = DragReader.payload(from: pb) else {
            log("QA fakedrop parse FAILED types=\(DragReader.describe(pb))"); return
        }
        log("QA fakedrop parsed=\(payload.debugLabel) page=(\(pageX),\(pageY))")
        // 先快照，验证结束后原地还原，避免 QA 弄脏用户真实的扇面配置
        callJS("window.__qaBackup = JSON.stringify(items)")
        lastDropAt = .distantPast
        handleDrop(point: NSPoint(x: pageX, y: pageY), payload: payload)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            let js = """
            (()=>{const after = JSON.stringify(items);
             const b = JSON.parse(window.__qaBackup || '[]');
             items.length = 0; b.forEach(v => items.push(v));
             save(); renderAll(); delete window.__qaBackup;
             return after;})()
            """
            self?.webView.evaluateJavaScript(js) { r, e in
                log("QA items(after drop)=\(r ?? "nil") err=\(e.map { "\($0)" } ?? "-")")
                log("QA 已还原原始配置")
            }
        }
    }

    /// 抢键盘焦点。
    ///
    /// **关键**：本 App 是 `LSUIElement`（无 Dock 图标）的 accessory App，
    /// macOS 认为它"没有理由被激活"，`NSApp.activate(...)` 会被直接拒绝
    /// （实测日志：连续 10 次重顶 isActive 全为 false → 输入框一个字都打不进去）。
    /// 临时切到 `.regular`（普通 App，Dock 里会出现图标）后系统才允许激活；
    /// 输入结束立刻切回 `.accessory`，图标随之消失。
    /// 提前切成 `.regular`：策略切换本身要 0.5~1s 才生效，若等打开输入框时才切，
    /// 用户在那一秒里敲的字会被系统投递给**上一个** App（例如浏览器）——那比"打不了字"更糟。
    private func ensureRegularPolicy(_ why: String) {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
        log("activationPolicy → regular（\(why)）")
    }

    private func grabKeyboardFocus(_ tag: String) {
        ensureRegularPolicy("抢焦点前兜底")
        NSApp.activate(ignoringOtherApps: true)
        _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(webView)
        log("抢键盘[\(tag)] policy=\(NSApp.activationPolicy().rawValue) isActive=\(NSApp.isActive) "
            + "panelKey=\(panel.isKeyWindow)")
    }

    /// 收起 3 秒后仍没再展开、也没有输入框开着 → 切回 `.accessory`（Dock 图标消失）
    private func scheduleAccessoryRestore() {
        accessoryRestore?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.panel.isVisible, !self.inputOpen else { return }
            self.releaseKeyboardFocus()
        }
        accessoryRestore = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: w)
    }

    private func releaseKeyboardFocus() {
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
            log("键盘用完，切回 accessory（Dock 图标消失）")
        }
    }

    /// 「从剪贴板添加」：完全不需要键盘的入口。
    /// 复用已被 22 条断言覆盖的 DragReader（它同时认文件与 public.url / text/uri-list）。
    /// 📋 按钮：把剪贴板里的内容**填进输入框**，等用户确认后才写入。
    ///
    /// **为什么不直接添加**：单击空圈时自动读剪贴板直接落条目，用户看不到内容、也没机会反悔，
    /// 实测会莫名其妙多出一条（用户报障：点了一下空圈，扇面里直接多出一个剪贴板里的网址）。
    /// 网址一律"只填不提交"；文件没法显示在网址框里，才直接添加。
    private func fillAskBoxFromClipboard(slot: Int, pb: NSPasteboard = .general) {
        guard let payload = DragReader.payload(from: pb) else {
            log("clipboardFill 无可用内容 types=\(DragReader.describe(pb))")
            callJS("clipboardMiss && clipboardMiss()")
            return
        }
        switch payload {
        case .file(let u):
            log("clipboardFill → file \(u.path)（文件直接添加）")
            callJS("addItemAt(\(slot), \(Bridge.jsStringLiteral(u.path)), \(FanWebView.isDirectory(u)))")
        case .web(let u, _):
            log("clipboardFill → url \(u.absoluteString)（只填入输入框，等待确认）")
            callJS("askInsert && askInsert(\(Bridge.jsStringLiteral(u.absoluteString)))")
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTINPUT=1` 端到端验证「页内输入框真能打字」——
    /// 唤出扇面 → 打开输入框 → 往**本 App** 的事件队列塞真实按键（不动全局输入、不抢用户鼠标键盘）
    /// → 回车 → 回读 `askInput.value` 与 `items`，确认网址条目建出来了 → 快照还原。
    private func runInputSmokeTestIfRequested() {
        guard ProcessInfo.processInfo.environment["CORNERFAN_TESTINPUT"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let sc = NSScreen.main else { return }
            self.show(on: sc)          // 复现真实场景：真人先唤出扇面，面板才是 key
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self else { return }
            self.callJS("window.__qaBackup = JSON.stringify(items)")
            self.callJS("askItemAny && askItemAny()")
            // 验证「关掉设置后输入框主动消失」
            if ProcessInfo.processInfo.environment["CORNERFAN_TESTBOXAUTOCLOSE"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self.webView.evaluateJavaScript("document.getElementById('askBox').className") { r, _ in
                        log("QA 点 + 退出编辑前 askBox=" + String(describing: r))
                        // 走用户真实路径：+ 按钮 → native toggleEdit → JS toggleEditMode()
                        self.callJS("toggleEditMode && toggleEditMode()")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            self.webView.evaluateJavaScript(
                                "JSON.stringify({box: document.getElementById('askBox').className,"
                                + " edit: document.body.classList.contains('edit')})") { r2, _ in
                                log("QA 点 + 之后 = " + String(describing: r2) + "（box 空串 + edit false = 正确）")
                                let js = """
                                (()=>{const b=JSON.parse(window.__qaBackup||'[]');items.length=0;
                                 b.forEach(v=>items.push(v));save();renderAll();delete window.__qaBackup;return 'restored';})()
                                """
                                self.webView.evaluateJavaScript(js) { r3, _ in log("QA 还原=" + String(describing: r3)) }
                            }
                        }
                    }
                }
                return
            }
            // 最坏情况：用户手快，打开输入框后 0.4s 就开始敲
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                log("QA input 0.4s后 isActive=\(NSApp.isActive) panelKey=\(self.panel.isKeyWindow) "
                    + "policy=\(NSApp.activationPolicy().rawValue)")
                self.typeText("example.com/typed")
                self.postKey(keyCode: 36, chars: "\r")          // 回车 = 写入网址
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    let probe = "JSON.stringify({box: document.getElementById('askBox').className,"
                        + " v: document.getElementById('askInput').value, i: items})"
                    self.webView.evaluateJavaScript(probe) { r, _ in
                        log("QA input 结果=\(r ?? "nil")")
                        let js = """
                        (()=>{const b=JSON.parse(window.__qaBackup||'[]');items.length=0;
                         b.forEach(v=>items.push(v));save();renderAll();
                         delete window.__qaBackup;return 'restored';})()
                        """
                        self.webView.evaluateJavaScript(js) { r2, _ in
                            log("QA input 还原=\(r2 ?? "nil")")
                        }
                    }
                }
            }
        }
    }

    /// 仅开发验证用：`CORNERFAN_SNAP=<out.png>` + `CORNERFAN_SNAP_MODE=idle|edit|ask|hover|menu`
    /// 让 App 自己展开面板 → 切状态 → `takeSnapshot` 存图 → 退出。
    /// 用 WKWebView 的 takeSnapshot 而不是 `cacheDisplay`（后者对 WebView 内容只会得到空白），
    /// 也不需要屏幕录制权限。会把透明底合成到中性灰上，方便判断半透明白扇面的层次。
    private func runSnapIfRequested() {
        guard let out = ProcessInfo.processInfo.environment["CORNERFAN_SNAP"], !out.isEmpty else { return }
        let mode = ProcessInfo.processInfo.environment["CORNERFAN_SNAP_MODE"] ?? "idle"
        snapping = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let sc = NSScreen.screens.first ?? NSScreen.main else { return }
            self.show(on: sc)
            // 截图钩子一律只读：先关掉落盘，任何注入的演示数据都不会污染用户配置
            self.callJS("window.__noSave = true")
            // 截图前注入一段 JS（仅内存生效，hook 用完即退出，不写回用户配置）：
            // 用来把扇面换成占位数据，避免把真实条目拍进文档截图
            if let js = ProcessInfo.processInfo.environment["CORNERFAN_SNAP_JS"], !js.isEmpty {
                self.callJS(js)
            }
            switch mode {
            case "edit":   self.callJS("toggleEditMode && toggleEditMode()")
            case "ask":    self.callJS("(()=>{const i=items.findIndex(x=>!x);openAskBox(i);"
                                       + "document.getElementById('askInput').value='https://example.com';})()")
            case "hover":  self.callJS("(()=>{const i=items.findIndex(x=>x);"
                                       + "showHoverLabel && showHoverLabel(items[i].name);})()")
            case "menu":   self.callJS("(()=>{const s=[...document.querySelectorAll('.slot')][3];"
                                       + "const r=s.getBoundingClientRect();"
                                       + "s.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,"
                                       + "clientX:r.left,clientY:r.top}));})()")
            default: break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.callJS("showFan && showFan()")     // 再推一次：刚 orderFront 时可能还没合成
            }
            if let hide = ProcessInfo.processInfo.environment["CORNERFAN_SNAP_HIDE"], !hide.isEmpty {
                let sels = hide.split(separator: ",").map { Bridge.jsStringLiteral(String($0)) }.joined(separator: ",")
                self.callJS("[\(sels)].forEach(s=>document.querySelectorAll(s).forEach(e=>e.style.display='none'))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                let cfg = WKSnapshotConfiguration()
                cfg.rect = self.webView.bounds
                self.webView.takeSnapshot(with: cfg) { img, err in
                    if let img, let tiff = img.tiffRepresentation,
                       let src = NSBitmapImageRep(data: tiff) {
                        // 合成到中性灰，否则透明区域看不出层次
                        let w = src.pixelsWide, h = src.pixelsHigh
                        let out_rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                       isPlanar: false, colorSpaceName: .deviceRGB,
                                                       bytesPerRow: 0, bitsPerPixel: 0)
                        if let o = out_rep, let ctx = NSGraphicsContext(bitmapImageRep: o) {
                            NSGraphicsContext.saveGraphicsState()
                            NSGraphicsContext.current = ctx
                            // CORNERFAN_SNAP_ALPHA=1 → 保留透明通道，背景交给外部合成
                            if ProcessInfo.processInfo.environment["CORNERFAN_SNAP_ALPHA"] != "1" {
                                NSColor(srgbRed: 0.35, green: 0.37, blue: 0.42, alpha: 1).setFill()
                                NSRect(x: 0, y: 0, width: w, height: h).fill()
                            }
                            src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
                            NSGraphicsContext.restoreGraphicsState()
                            if let png = o.representation(using: .png, properties: [:]) {
                                try? png.write(to: URL(fileURLWithPath: out))
                                log("QA snap(\(mode)) → \(out) \(w)x\(h)")
                            }
                        }
                    } else {
                        log("QA snap FAILED \(err.map { "\($0)" } ?? "-")")
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTDRAGEND=1` —— 验证拖拽高亮一定会被清掉：
    /// ① 走真实原生通路（`webView.onDragState?(false)`，即 draggingExited/Ended 调的那个）；
    /// ② 再验证兜底超时（故意不发结束消息，1.2s 后页面应自行清掉）。
    private func runDragHighlightSmokeTestIfRequested() {
        guard ProcessInfo.processInfo.environment["CORNERFAN_TESTDRAGEND"] == "1" else { return }
        let count = "document.querySelectorAll('.slot.dragover').length"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self, let sc = NSScreen.main else { return }
            self.show(on: sc)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let mid = "(()=>{const s=[...document.querySelectorAll('.slot')].find(e=>!e.classList.contains('filled'));"
                    + "if(!s)return 'no-slot';const r=s.getBoundingClientRect();"
                    + "cornerFanNativeDrag(r.left+r.width/2, r.top+r.height/2);return " + count + ";})()"
                self.webView.evaluateJavaScript(mid) { r, _ in
                    log("QA 拖拽高亮 设置后 count=" + String(describing: r))
                    // ① 真实通路：原生侧报告拖拽结束
                    self.webView.onDragState?(false)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        self.webView.evaluateJavaScript(count) { r1, _ in
                            log("QA 结束消息后 count=" + String(describing: r1) + "（0 = 已清）")
                            // ② 兜底：只画高亮，不发结束消息
                            self.webView.evaluateJavaScript(mid) { r2, _ in
                                log("QA 兜底测试 设置后 count=" + String(describing: r2))
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    self.webView.evaluateJavaScript(count) { r3, _ in
                                        log("QA 兜底 1.8s 后 count=" + String(describing: r3) + "（0 = 超时自清）")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTPASTE=<url>` —— 打开输入框，造一个「Chrome 复制网页」形态的
    /// **命名**剪贴板（不碰用户真实剪贴板），合成一次 ⌘V，回读输入框并提交。
    /// ⚠️ 局限：`NSApp.postEvent` 把事件直接投进队列，**绕过「窗口必须是 key」这一层**，
    /// 所以它验证的是「本地监视器 → pasteIntoAskBox → JS 插入 → 提交」这条链路，
    /// 不能证明「App 未激活时用户敲 ⌘V 也能生效」——那取决于系统是否允许激活。
    private func runPasteSmokeTestIfRequested() {
        guard let spec = ProcessInfo.processInfo.environment["CORNERFAN_TESTPASTE"], !spec.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self, let sc = NSScreen.main else { return }
            self.show(on: sc)
            self.callJS("window.__qaBackup = JSON.stringify(items)")
            self.callJS("toggleEditMode && toggleEditMode()")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                self.callJS("(()=>{const i=items.findIndex(x=>!x); openAskBox(i);})()")
                let pb = NSPasteboard(name: NSPasteboard.Name("cornerfan.qa.paste"))
                pb.clearContents()
                pb.setString("<html>body</html>", forType: NSPasteboard.PasteboardType("public.html"))
                pb.setString("Some article body without any link", forType: DragReader.utf8Text)
                pb.setString(spec, forType: DragReader.chromiumSourceURL)
                self.pasteboardOverride = pb
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: self.panel.windowNumber, context: nil,
                                                characters: "v", charactersIgnoringModifiers: "v",
                                                isARepeat: false, keyCode: 9) {
                        NSApp.postEvent(e, atStart: false)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        self.webView.evaluateJavaScript("document.getElementById('askInput').value") { r, _ in
                            log("QA ⌘V 输入框 = " + String(describing: r) + "  期望 = " + spec)
                            self.pasteboardOverride = nil
                            self.callJS("commitAskBox && commitAskBox()")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                self.webView.evaluateJavaScript(
                                    "JSON.stringify(items.filter(Boolean).map(x => x.url || x.name))") { r2, _ in
                                    log("QA ⌘V 提交后条目 = " + String(describing: r2))
                                    // 测完立刻还原用户配置：commitAskBox 会 save()，不还原就会留垃圾条目
                                    let js = """
                                    (()=>{const b=JSON.parse(window.__qaBackup||'[]');items.length=0;
                                     b.forEach(v=>items.push(v));save();renderAll();
                                     delete window.__qaBackup;return 'restored';})()
                                    """
                                    self.webView.evaluateJavaScript(js) { r3, _ in
                                        log("QA ⌘V 还原=" + String(describing: r3))
                                        NSApp.terminate(nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// 仅开发验证用：验证「保持登录」真的能跨重启保留登录态。
    ///
    /// - `CORNERFAN_TESTSESSION=<url>`：打开常驻窗口 → 等页面写入**会话 cookie** →
    ///   跑一遍保活（会话 cookie 转 30 天持久）→ 打印 cookie 清单 → 关窗（**不删 cookie**）
    /// - `CORNERFAN_TESTCOOKIES=1`：重启后只读 cookie 存储并打印 → 这时还能看到带过期时间的
    ///  那个 cookie，就证明"关掉浏览器/退过 App 也不掉登录"这条链路成立，随后清理测试 cookie。
    ///
    /// 用本地 `python3` 起的测试服务器（`Set-Cookie` 不带 Expires，即会话 cookie）做验证，
    /// 不碰任何真实站点，也不需要登录。
    private func runSessionSmokeTestIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if env["CORNERFAN_TESTCOOKIES"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                ResidentWeb.shared.dumpCookies(tag: "重启后") {
                    let host = env["CORNERFAN_TESTHOST"] ?? "127.0.0.1"
                    ResidentWeb.shared.deleteCookies(matchingHost: host) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
                    }
                }
            }
            return
        }
        if env["CORNERFAN_TESTRESTORE"] == "1" {      // 重启后：检查是否自动恢复 + 登录态是否还在
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                log("QA 恢复检查 liveURLs=\(ResidentWeb.shared.liveURLs)")
                ResidentWeb.shared.dumpCookies(tag: "恢复后") {
                    ResidentWeb.shared.closeAll()                       // 收尾：清掉清单
                    let host = env["CORNERFAN_TESTHOST"] ?? "127.0.0.1"
                    ResidentWeb.shared.deleteCookies(matchingHost: host) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            log("QA 收尾完成：清单清空=\(ResidentWeb.shared.liveURLs)")
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
            return
        }
        guard let url = env["CORNERFAN_TESTSESSION"], !url.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            log("QA session 打开 \(url)")
            _ = ResidentWeb.shared.open(url: url, name: "QA Local", inMemory: true, show: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                ResidentWeb.shared.dumpCookies(tag: "首次") {
                    // 不显式关窗：直接退出，验证「退出时清单不会被清空」
                    log("QA session 收尾：退出，清单应保留 = \(ResidentWeb.shared.liveURLs)")
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTSTYLE=1` —— 把关键元素的**计算样式**打出来，
    /// 用来定位"CSS 写了但没生效"这类问题（比肉眼猜快得多）。
    private func runStyleProbeIfRequested() {
        guard ProcessInfo.processInfo.environment["CORNERFAN_TESTSTYLE"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let js = """
                JSON.stringify((()=>{
                  const pick=(sel,prop)=>{const e=document.querySelector(sel);return e?getComputedStyle(e)[prop]:'NO-EL';};
                  const at=(x,y)=>document.elementsFromPoint(x,y).slice(0,6)
                      .map(e=>e.tagName+'.'+(e.getAttribute('class')||'?')+'['+getComputedStyle(e).fill+']').join(' > ');
                  const probe=[[70,278],[74,278],[80,278],[95,278],[138,278]];
                  return {hits:probe.map(p=>p+'='+at(p[0],p[1])),
                    body:document.body.className,
                    // 当前扇面里到底有什么（排查"是否残留测试条目"时一眼可见）
                    items:items.filter(Boolean).map(x=>x.name),
                    rawSlots:items.map((x,i)=>x?i:null).filter(x=>x!==null),
                    plateFill:pick('#settingsLayer .plate','fill'),
                    capFill:pick('#settingsLayer .cap','fill'),
                    trackStroke:pick('#settingsLayer .track','stroke'),
                    askBg:pick('#askBox','backgroundColor'),
                    toastBg:pick('#toast','backgroundColor')};
                })())
                """
                self.webView.evaluateJavaScript(js) { r, _ in
                    log("QA 计算样式 = " + String(describing: r))
                }
            }
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTOPEN=1` —— 只查询 https 链接的默认处理 App（Chrome？），
    /// **不真的打开浏览器**，用于确认"交给默认浏览器"这条设置符合预期。
    private func runDefaultBrowserCheckIfRequested() {
        guard ProcessInfo.processInfo.environment["CORNERFAN_TESTOPEN"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let probe = URL(string: "https://example.com")!
            let app = NSWorkspace.shared.urlForApplication(toOpen: probe)
            log("QA 默认浏览器 = \(app?.path ?? "未解析出来")")
        }
    }

    /// 仅开发验证用：`CORNERFAN_TESTCLIP=1` —— 用**命名**剪贴板验证「从剪贴板添加」
    /// 的网址/文件两条路（绝不读改写用户的真实剪贴板）。
    private func runClipboardSmokeTestIfRequested() {
        guard ProcessInfo.processInfo.environment["CORNERFAN_TESTCLIP"] == "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self else { return }
            self.callJS("window.__qaBackup = JSON.stringify(items)")
            self.callJS("toggleEditMode && toggleEditMode()")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                // 先打开「添加到这里」卡片：📋 只往框里填，所以必须先有卡片
                self.callJS("(()=>{const i=items.findIndex(x=>!x); openAskBox(i);})()")
                self.runClipboardCases()
            }
        }
    }

    /// 三个剪贴板形态逐个过一遍。期望：**网址只填进输入框（条目数不变），文件才直接进扇面**。
    private func runClipboardCases() {
        let cases: [(String, Int, [NSPasteboard.PasteboardType: String])] = [
            ("链接", 0, [.URL: "https://example.com/from-clip",
                       DragReader.urlName: "Example From Clip",
                       DragReader.uriList: "https://example.com/from-clip"]),
            // 用户报障的真实形态：Chrome「复制网页」——没有 public.url，正文在纯文本里
            ("Chrome复制网页", 2, [
                NSPasteboard.PasteboardType("public.html"): "<html>body</html>",
                NSPasteboard.PasteboardType("Apple HTML pasteboard type"): "<html>body</html>",
                DragReader.utf8Text: "Some article body without any link",
                DragReader.chromiumSourceURL: "https://example.com/from-chrome-page",
                NSPasteboard.PasteboardType("org.chromium.internal.source-rfh-token"): "tok",
            ]),
            ("文件", 1, [.fileURL: "file:///Applications/Safari.app"]),
        ]
        var i = 0
        func next() {
            guard i < cases.count else {
                let js = """
                (()=>{const b=JSON.parse(window.__qaBackup||'[]');items.length=0;
                 b.forEach(v=>items.push(v));save();renderAll();
                 delete window.__qaBackup;return 'restored';})()
                """
                self.webView.evaluateJavaScript(js) { r, _ in log("QA clip 还原=\(r ?? "nil")") }
                return
            }
            let (tag, slot, kv) = cases[i]; i += 1
            let pb = NSPasteboard(name: NSPasteboard.Name("cornerfan.qa.clip.\(UUID().uuidString)"))
            pb.clearContents()
            for (t, v) in kv { pb.setString(v, forType: t) }
            self.fillAskBoxFromClipboard(slot: slot, pb: pb)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                // 同时回读**目标槽位**的名字：光看总数会被"覆盖已占用槽位"骗过去
                self.webView.evaluateJavaScript(
                    "JSON.stringify({box:document.getElementById('askInput').value,"
                    + " n:items.filter(Boolean).length, at:(items[\(slot)]||{}).name||null})") { r, _ in
                    log("QA clipFill [\(tag)] 输入框/条目数/该槽位 = \(r ?? "nil")")
                    // 换下一个用例前清空输入框、保证卡片仍在
                    self.callJS("(()=>{askInput.value='';const i=items.findIndex(x=>!x); openAskBox(i);})()")
                    next()
                }
            }
        }
        next()
    }

    /// 把按键塞进**本 App 自己**的事件队列：不调用 CGEvent、不需要辅助功能权限、不会抢用户的输入焦点
    private func postKey(keyCode: UInt16, chars: String) {
        let t = ProcessInfo.processInfo.systemUptime
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                        timestamp: t, windowNumber: panel.windowNumber, context: nil,
                                        characters: chars, charactersIgnoringModifiers: chars,
                                        isARepeat: false, keyCode: keyCode) {
                NSApp.postEvent(e, atStart: false)
            }
        }
    }

    private func typeText(_ s: String) {
        for ch in s { postKey(keyCode: 0, chars: String(ch)) }
    }

    @objc private func showFromMenu(_ sender: Any?) {
        guard let screen = NSScreen.main else { return }
        show(on: screen)
    }

    /// 落点处理（WebView 与容器共享，500ms 内去重）
    private func handleDrop(point: NSPoint, payload: DragPayload) {
        if Date().timeIntervalSince(lastDropAt) < 0.5 { return }
        lastDropAt = Date()
        switch payload {
        case .file(let url):
            log("handleDrop path=\(url.path) point=\(point)")
            callJS(Bridge.dropMessage(x: point.x, y: point.y,
                                      path: url.path,
                                      isDir: FanWebView.isDirectory(url)))
        case .web(let url, let name):
            log("handleDrop url=\(url.absoluteString) name=\(name ?? "-") point=\(point)")
            callJS(Bridge.dropURLMessage(x: point.x, y: point.y,
                                         url: url.absoluteString, name: name))
        }
    }

    /// + 按钮：单击切换编辑模式（设置是扇面外那层弧环）；**双击直接进「添加到这里」对话框**
    @objc private func toggleEdit(_ sender: Any?) {
        let clicks = NSApp.currentEvent?.clickCount ?? 1
        log("toggleEdit from native clicks=\(clicks)")
        if clicks >= 2 {                       // 双击 + = 给第一个空圈添加（网址或文件）
            callJS("askItemAny && askItemAny()")
            return
        }
        callJS("toggleEditMode && toggleEditMode()")
    }

    /// 编辑模式下双击空圈 / 右键「选择文件…」→ 系统文件选择器
    private func pickFile(idx: Int) {
        log("pickFile idx=\(idx)")
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = true
        open.allowsMultipleSelection = false
        open.treatsFilePackagesAsDirectories = false  // .app 视为应用
        open.prompt = "添加到扇面"
        let resp = open.runModal()
        // 【重要】系统面板会把 App 的激活态带走 → 关闭后必须重新抢回键盘焦点，
        // 否则用户点过一次「选择文件」之后，输入框就再也打不进字（实测就是这个现象）。
        if inputOpen { grabKeyboardFocus("文件选择器关闭后") }
        if resp == .OK, let url = open.url {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            log("picked \(url.path)")
            callJS("addItemAt(\(idx), \(Bridge.jsStringLiteral(url.path)), \(isDir))")
        }
    }

    /// ⌘V：把剪贴板塞进页内输入框。
    ///
    /// 优先用解析出来的**网址**（Chrome 复制网页时纯文本是正文，网址在私有类型里 → 见 DragReader），
    /// 拿不到网址就退回纯文本，两者都没有就响一声。
    private func pasteIntoAskBox() {
        let pb = pasteboardOverride ?? NSPasteboard.general
        var text: String?
        if let u = DragReader.webURL(pb) {
            text = u.absoluteString
            log("⌘V → url \(u.absoluteString)")
        } else if let s = pb.string(forType: .string), !s.isEmpty {
            text = s
            log("⌘V → text \(s.count) 字")
        }
        guard let t = text else {
            log("⌘V 剪贴板没有可用内容 types=\(DragReader.describe(pb))")
            NSSound.beep()
            return
        }
        callJS("askInsert && askInsert(\(Bridge.jsStringLiteral(t)))")
    }

    @objc private func closeAllSessions(_ sender: Any?) {
        ResidentWeb.shared.closeAll()
    }

    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }

    func callJS(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: 热角检测：光标贴右下角呼出
    private func pollMouse() {
        let m = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(m, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let f = screen.frame
        let dragging = NSEvent.pressedMouseButtons != 0
        // 拖拽中把热区放大到 110px：从浏览器/访达把链接、文件拖过来时不必精确命中那 10px 角。
        // 但只在编辑模式下放大 —— 平时拖着东西经过角落不该把扇面叫出来，
        // 因为非编辑模式根本不收拖入（收了也只能弹个"先点 +"）。
        let zone: CGFloat = (dragging && editModeOn) ? 110 : 10
        let nearCorner = m.x >= f.maxX - zone && m.y <= f.minY + zone

        // 心跳：确认定时器在跑
        if Date().timeIntervalSince(lastBeat) > 2 {
            lastBeat = Date()
            log("beat m=\(m) visible=\(panel.isVisible) edit=\(editModeOn) drag=\(isDragging) pass=\(panel.ignoresMouseEvents) delay=\(hideDelay)")
        }

        // ① 呼出（永远优先，编辑模式也不能挡住热角）
        if nearCorner {
                hideWork?.cancel(); hideWork = nil
            accessoryRestore?.cancel(); accessoryRestore = nil
            if !panel.isVisible {
                log("nearCorner trigger at \(m) dragging=\(dragging)")
                show(on: screen, activate: !dragging)   // 拖拽中激活会打断别的 App 的拖拽会话
            }
            return
        }

        guard panel.isVisible else { return }

        // ② 穿透状态：**必须在拖拽判断之前更新**。
        //    旧版把这段放在 `pressedMouseButtons != 0 → return` 之后，导致鼠标按下期间
        //    ignoresMouseEvents 一直停在 true，拖到扇面上的链接/文件被系统直接丢弃。
        let d = cornerDistance(screen)
        let shouldPassThrough = d > visibleRadius(screen: screen) && !inputOpen
        if panel.ignoresMouseEvents != shouldPassThrough {
            panel.ignoresMouseEvents = shouldPassThrough
            log("pass-through = \(shouldPassThrough) (d=\(Int(d)))")
        }

        // ③ 收起判断：拖拽中（含按键按住，例如从访达拖文件）或编辑模式保持常显
        if snapping {
            hideWork?.cancel(); hideWork = nil
            panel.ignoresMouseEvents = false
            return
        }
        if inputOpen {
            hideWork?.cancel(); hideWork = nil
            // 焦点守护：系统可能在自激活约 1 秒后把 App 降权（实测 macOS 26），
            // 那样页内输入框就收不到键盘了。低频重新顶一次（有上限，不死循环）。
            if !panel.isKeyWindow, focusNudges < 10,
               Date().timeIntervalSince(lastFocusNudge) > 0.4 {
                lastFocusNudge = Date(); focusNudges += 1
                grabKeyboardFocus("焦点守护第\(focusNudges)次")
            }
            return
        }
        if isDragging || dragging || editModeOn {
            hideWork?.cancel(); hideWork = nil
            return
        }
        if !shouldPassThrough {
            hideWork?.cancel(); hideWork = nil
        } else if hideWork == nil {
            log("schedule hide in \(hideDelay)s (d=\(Int(d)))")
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.panel.isVisible else { return }
                log("hide → fade out")
                self.callJS("hideFanNative && hideFanNative()")
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.26
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.panel.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    if self.panel.alphaValue < 0.05 {
                        self.panel.orderOut(nil)
                        if self.needsShrinkAfterHide {
                            self.needsShrinkAfterHide = false
                            self.applyLayout()      // 隐藏之后再缩回非编辑尺寸
                        }
                        self.scheduleAccessoryRestore()
                    }
                })
            }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, hideDelay), execute: w)
        }
    }

    /// 可见半径：非编辑 = 扇形半径；编辑 = 含设置弧环
    /// 「鼠标还在扇面里」的判定半径：超过就点击穿透，把电脑还给用户。
    /// 必须覆盖到最外层可交互元素，否则外面那圈会变成「看得见、点不到」：
    ///   常态：玻璃底板外沿 356 → 360
    ///   编辑：设置弧环外沿 434、滑轨 r=396 → 440
    private func visibleRadius(screen: NSScreen) -> CGFloat {
        editModeOn ? 440 : 360
    }

    /// 光标到屏幕右下角的距离
    private func cornerDistance(_ screen: NSScreen) -> CGFloat {
        let f = screen.frame
        let m = NSEvent.mouseLocation
        return hypot(m.x - f.maxX, m.y - f.minY)
    }

    /// 面板按当前模式自适应尺寸（右下角锚定）
    private func applyLayout() {
        guard let screen = NSScreen.screens.first(where: {
            NSMouseInRect(NSEvent.mouseLocation, $0.frame, false)
        }) ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let s = side
        var f = panel.frame
        f.size = NSSize(width: s, height: s)
        f.origin = NSPoint(x: vf.maxX - s, y: vf.minY)
        panel.setFrame(f, display: true)
        webView.frame = NSRect(x: 0, y: 0, width: s, height: s)
        webView.superview?.frame = NSRect(x: 0, y: 0, width: s, height: s)
        plusButton.frame = plusButtonFrame(for: s)
        refreshPlusButton(animated: false)
        log("layout side=\(s) passRadius=\(visibleRadius(screen: screen)) edit=\(editModeOn)")
    }

    private func show(on screen: NSScreen, activate: Bool = true) {
        // 面板尺寸与当前模式不符时（例如上次是在编辑态被隐藏的）先纠正
        if abs(panel.frame.width - side) > 0.5 { applyLayout() }
        let vf = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.maxX - side, y: vf.minY))
        let wasVisible = panel.isVisible && panel.alphaValue > 0.05
        // 必须先激活 App，否则 WKWebView 不处理鼠标事件（点击全部失效）。
        // 但拖拽进行中不能激活：会抢走源 App 的焦点、可能直接终止那次拖拽会话。
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFront(nil)       // 拖拽中：只要出现在屏幕上就能接收落点
        }
        panel.ignoresMouseEvents = false
        if !wasVisible {
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
        }
        ensureRegularPolicy("扇面展开，提前备好键盘能力")
        log("show panel origin=\(panel.frame.origin) activate=\(activate)")
        // 原生模式：面板可见 = 扇面可见（页面自身热区逻辑已禁用）
        callJS("showFan && showFan()")
    }

    // MARK: JS 消息
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let type = d["type"] as? String else { return }
        log("js message: \(type)")
        switch type {
        case "openExternal":
            // 默认模式：交给系统默认浏览器打开（登录态沿用浏览器自己的）
            if let raw = d["url"] as? String, let u = URL(string: raw) {
                log("openExternal \(raw)")
                NSWorkspace.shared.open(u)
            }
        case "openSession":
            // 「保持登录」模式：本 App 自己承载并保活（登录态留在本 App 的持久化存储里），
            // 同时**也**用默认浏览器打开一份 —— 用户明确要求两边都要。
            if let raw = d["url"] as? String {
                let firstTime = !ResidentWeb.shared.isLive(raw)
                // 首次（还没有那个窗口）才把它显示出来，好让用户在里面登录一次；
                // 之后就一直留在后台保活，不再抢焦点。
                let ok = ResidentWeb.shared.open(url: raw, name: d["name"] as? String, show: firstTime)
                if !ok { callJS("showToast && showToast('⚠️', '这个网址不能用常驻窗口打开')") }
                let alsoBrowser = (d["alsoBrowser"] as? Bool) ?? true
                if alsoBrowser, let u = URL(string: raw) { NSWorkspace.shared.open(u) }
                log("openSession \(raw) 首次=\(firstTime) 同时开浏览器=\(alsoBrowser)")
            }
        case "closeSession":
            if let raw = d["url"] as? String { ResidentWeb.shared.close(url: raw) }
        case "closeAllSessions":
            ResidentWeb.shared.closeAll()
        case "focusInput":
            // 页内输入框要打字 → 把面板顶成 key 并把第一响应者交给 WebView。
            // （这正是"能不Modal就Modal"的原因：NSAlert 需要一个新窗口拿到 key，
            //   Accessory App 拉激活常被系统拒绝，于是字打不进去；面板本来就能成为 key。）
            inputOpen = (d["on"] as? Bool) == true
            if inputOpen { focusNudges = 0; lastFocusNudge = .distantPast }
            if inputOpen {
                grabKeyboardFocus("打开输入框")
                // 策略切换（accessory → regular）需要一点时间才生效，切换完成后要再抓一次
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.inputOpen, !self.panel.isKeyWindow else { return }
                    self.grabKeyboardFocus("策略切换后")
                }
            } else {
                releaseKeyboardFocus()
            }
            log("focusInput on=\(inputOpen) policy=\(NSApp.activationPolicy().rawValue) "
                + "isActive=\(NSApp.isActive) panelKey=\(panel.isKeyWindow) "
                + "first=\(panel.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "nil")")
        case "open":
            // 类型 + 存在性检查，拒绝空路径与已失效路径
            if let p = d["path"] as? String, !p.isEmpty,
               FileManager.default.fileExists(atPath: p) {
                log("open \(p)")
                NSWorkspace.shared.open(URL(fileURLWithPath: p))
            } else {
                log("open REJECTED path=\(d["path"] ?? "nil")")
            }
        case "clipboardFill":
            fillAskBoxFromClipboard(slot: (d["idx"] as? NSNumber)?.intValue ?? 0)
        case "pick":
            if let idx = (d["idx"] as? NSNumber)?.intValue { pickFile(idx: idx) }
        case "dropResult":
            // JS 侧回执：落点到底有没有命中圆圈。拖拽类问题看这一行就能定位是坐标还是解析。
            let kind = (d["kind"] as? String) ?? "?"
            let x = (d["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (d["y"] as? NSNumber)?.doubleValue ?? 0
            if kind == "hit" {
                log("dropResult HIT idx=\((d["idx"] as? NSNumber)?.intValue ?? -1) "
                    + "name=\((d["name"] as? String) ?? "-") page=(\(Int(x)),\(Int(y)))")
            } else {
                log("dropResult MISS page=(\(Int(x)),\(Int(y))) —— 落点不在任何圆圈上")
            }
        case "edit":
            let on = (d["on"] as? Bool) == true
            editModeOn = on
            refreshPlusButton()
            log("plusBtn \(on ? "→×" : "→+") frame=\(plusButton.frame) panelW=\(Int(panel.frame.width))")
            if on {
                applyLayout()
            } else {
                // 退出编辑：等面板隐藏动画播完再缩回小尺寸，否则会把设置环切掉
                needsShrinkAfterHide = true
            }
        case "setOpacity":
            if let v = (d["v"] as? NSNumber)?.doubleValue {
                fanOpacity = v
                log("opacity = \(v)")
            }
        case "setDelay":
            if let v = (d["v"] as? NSNumber)?.doubleValue {
                hideDelay = v
                log("hideDelay = \(v)")
            }
        case "icon":
            // 取 macOS 真实图标 → 缩放到 96px 位图 → PNG dataURL 回填给 JS。
            // 失败时也要回调（传空串）：JS 靠它给条目打「路径失效」角标，
            // 否则 App 被卸载/改名后格子只会静默变成字母块。
            if let p = d["path"] as? String, !p.isEmpty,
               let idx = (d["idx"] as? NSNumber)?.intValue {
                var payload = ""
                if FileManager.default.fileExists(atPath: p) {
                    payload = Self.iconDataURL(for: p) ?? ""
                    if payload.isEmpty { log("icon FAILED path=\(p)") }
                    else { log("icon ok idx=\(idx) bytes=\(payload.count) path=\(p)") }
                } else {
                    log("icon MISSING path=\(p)")
                }
                callJS("cornerFanNativeIcon && cornerFanNativeIcon(\(idx), \(Bridge.jsStringLiteral(payload)))")
            }
        case "quit":
            NSApp.terminate(nil)
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        callJS("document.body.classList.add('native')")
        // 已有配置里的真实图标按需补取
        callJS("cornerFanSyncIcons && cornerFanSyncIcons()")
        callJS("applySettings && applySettings(\(Bridge.number(CGFloat(fanOpacity))), \(Bridge.number(CGFloat(hideDelay))))")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        // 退出前最后保活一次：把还剩的会话 cookie 写成持久 cookie，
        // 否则下次启动又要重新登录（会话 cookie 只活在内存里）
        ResidentWeb.shared.markTerminating()          // 先标记：关窗不再改写清单
        ResidentWeb.shared.persistSessionCookies(reason: "退出前")
        log("appWillTerminate")
    }
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // 无 Dock 图标
app.run()
