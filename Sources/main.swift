import AppKit

/// 위젯을 띄울 곳. 모니터 이름이거나, nil이면 작은 창.
enum Placement {
    private static let windowMode = "@window"

    static var screen: String? {
        get {
            if let s = UserDefaults.standard.string(forKey: "screen") { return s == windowMode ? nil : s }
            // 고른 적이 없으면 하기비스 미니 모니터("HDMI"로 잡힌다)를 찾고, 없으면 작은 창으로 시작한다.
            guard NSScreen.screens.contains(where: { $0.localizedName == "HDMI" }) else { return nil }
            UserDefaults.standard.set("HDMI", forKey: "screen")
            return "HDMI"
        }
        set { UserDefaults.standard.set(newValue ?? windowMode, forKey: "screen") }
    }

    static var origin: NSPoint? {
        get { UserDefaults.standard.string(forKey: "windowOrigin").map(NSPointFromString) }
        set { UserDefaults.standard.set(newValue.map(NSStringFromPoint), forKey: "windowOrigin") }
    }
}

final class PixelView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor(red: 0x12 / 255, green: 0x12 / 255, blue: 0x1F / 255, alpha: 1)
        for l in [base, stage] {
            l.magnificationFilter = .nearest
            l.contentsGravity = .resize
            layer?.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 캐릭터가 움직이는 띠(stage)를 나머지 화면(base) 위에 겹쳐, 움직일 때 그 띠만 바꾼다.
    private let base = CALayer(), stage = CALayer()
    private var baseKey: Scene.BaseKey?, stageCanvas: Canvas?

    override func layout() {
        super.layout()
        let k = min(bounds.width / CGFloat(Canvas.width), bounds.height / CGFloat(Canvas.height))
        let size = CGSize(width: CGFloat(Canvas.width) * k, height: CGFloat(Canvas.height) * k)
        let o = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        base.frame = CGRect(origin: o, size: size)
        stage.frame = CGRect(x: o.x, y: o.y + CGFloat(Canvas.height - Scene.stage.upperBound) * k,
                             width: size.width, height: CGFloat(Scene.stage.count) * k)
        CATransaction.commit()
    }

    /// 달라진 부분만 다시 그린다.
    func show(_ s: SceneState) {
        let key = Scene.BaseKey(s), walker = Scene.walker(s)
        guard key != baseKey || walker != stageCanvas else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if key != baseKey { base.contents = Scene.base(s).image(); baseKey = key }
        if walker != stageCanvas { stage.contents = walker.image(); stageCanvas = walker }
        CATransaction.commit()
    }

    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onClick()
        if Placement.screen == nil { window?.performDrag(with: event) }
    }
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let view = PixelView(frame: .zero)
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    let sampler = SystemSampler()
    let claudeQueue = DispatchQueue(label: "claude", qos: .utility)
    let codexQueue = DispatchQueue(label: "codex", qos: .utility)
    let statsQueue = DispatchQueue(label: "stats", qos: .utility)
    let agyQueue = DispatchQueue(label: "agy", qos: .utility)
    var state = SceneState()
    var timer: Timer?
    var resting = false, screensAsleep = false
    var nextStats = Date.distantPast, nextNetwork = Date.distantPast, nextUsage = Date.distantPast, nextStatus = Date.distantPast
    var sessions = SessionStatus.Cache()
    var watcher = LimitWatcher(saved: UserDefaults.standard.data(forKey: "lastLimits"))
    var resetsChecked = Date(), holdUntil = Date.distantPast
    var dismissed = Date.distantPast
    var pending: Set<Account> = []
    var logins: [Account: Process] = [:]

    func applicationDidFinishLaunching(_ n: Notification) {
        window.contentView = view
        state.accounts = .load()
        view.menu = NSMenu(); view.menu?.delegate = self
        view.onClick = { [weak self] in self?.dismissed = Date(); self?.refreshStatus() } // 누르면 DONE 말풍선을 치운다
        window.isReleasedWhenClosed = false
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(place),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        state.usage.orgs = UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:]
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        place()
    }

    @objc func screensSlept() { screensAsleep = true; updateTimer() }
    @objc func screensWoke() {
        screensAsleep = false
        holdUntil = Date() + 5 // 네트워크가 다시 연결될 틈을 준다
        nextUsage = max(nextUsage, holdUntil)
        updateTimer()
    }

    /// 보이지 않으면 완전히 멈추고, 캐릭터가 자는 동안은 1초에 한 번만 움직인다.
    func updateTimer() {
        guard window.isVisible, !screensAsleep else { timer?.invalidate(); timer = nil; return }
        let rest = state.asleep && !state.blinking
        if timer != nil, rest == resting { return }
        timer?.invalidate(); resting = rest
        // 쉴 때는 시계가 제때 바뀌도록 초가 바뀌는 순간에 맞춘다.
        let now = Date.timeIntervalSinceReferenceDate
        let t = Timer(fire: Date(timeIntervalSinceReferenceDate: rest ? floor(now) + 1.01 : now + 0.01),
                      interval: rest ? 1 : 0.125, repeats: true) { [weak self] _ in self?.frame() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 고른 모니터가 빠지면 숨고, 다시 꽂으면 돌아온다.
    @objc func place() {
        if let name = Placement.screen {
            guard let s = NSScreen.screens.first(where: { $0.localizedName == name }) else { window.orderOut(nil); updateTimer(); return }
            window.level = .statusBar // 이 모니터에 뜨는 메뉴 막대까지 덮는다
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.hasShadow = false
            window.setFrame(s.frame, display: true)
        } else {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
            window.hasShadow = true
            var f = NSRect(x: 0, y: 0, width: Canvas.width * 2, height: Canvas.height * 2)
            let main = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? f
            f.origin = Placement.origin ?? NSPoint(x: main.maxX - f.width - 20, y: main.maxY - f.height - 20)
            // 저장한 자리의 모니터가 없어졌으면 주 화면으로 옮긴다.
            if !NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: f.midX, y: f.midY)) }) {
                f.origin = NSPoint(x: main.maxX - f.width - 20, y: main.maxY - f.height - 20)
            }
            window.setFrame(f, display: true)
        }
        window.orderFrontRegardless()
        updateTimer()
    }

    func windowDidMove(_ n: Notification) {
        if Placement.screen == nil, window.frame.width == CGFloat(Canvas.width * 2) { Placement.origin = window.frame.origin }
    }

    /// 고른 모니터가 없어 숨어 있을 때 앱을 다시 열면 작은 창으로 보여준다.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !window.isVisible { Placement.screen = nil }
        place()
        return false
    }

    func refreshStats() {
        // 네트워크 측정은 외부 도구를 실행하므로, 쉬는 동안은 절반만 한다.
        let now = Date(), network = now >= nextNetwork || nextNetwork > now + 4
        if network { nextNetwork = now + (resting ? 3.9 : 1.9) }
        statsQueue.async {
            let s = self.sampler.sample(network: network)
            DispatchQueue.main.async { self.state.stats = s; self.state.mood.update(cpu: s.cpu) }
        }
    }

    /// 실패한 조회는 이전 값을 그대로 두고, 오래되면 화면에서 흐려진다.
    @objc func refreshUsage() { state.accounts.shown.forEach(refresh) }

    func queue(_ a: Account) -> DispatchQueue { a.kind == .codex ? codexQueue : a.kind == .agy ? agyQueue : claudeQueue }

    /// 한도가 초기화되면 다음 조회를 기다리지 않고 그 계정만 다시 조회한다. 서버에 반영될 시간을 5초 준다.
    /// 초기화 시각마다 한 번만 하므로, 서버가 옛 값을 주더라도 조회가 반복되지 않는다.
    func refreshAfterReset(_ now: Date) {
        guard now >= holdUntil else { return }
        let passed = resetsChecked.addingTimeInterval(-5)..<max(resetsChecked, now).addingTimeInterval(-5)
        resetsChecked = now
        for a in state.accounts.shown where state.usage.values[a.id]?.limits.contains(where: { $0.resetsAt.map(passed.contains) ?? false }) == true {
            refresh(a)
        }
    }

    func refresh(_ a: Account) {
        guard pending.insert(a).inserted else { return } // 계정이 많아 느리면 조회가 쌓이지 않게 한다
        let last = state.usage.values[a.id], known = last?.week != nil || last?.fiveHour != nil ? last?.org : nil
        queue(a).async {
            let u = a.usage(knownOrg: known)
            DispatchQueue.main.async {
                self.pending.remove(a)
                guard self.state.accounts.shown.contains(a) else { return } // 조회 중에 숨기거나 제거한 계정
                guard let u else { self.state.usage.failures[a.id, default: 0] += 1; return }
                self.state.usage.failures[a.id] = 0
                self.state.usage.values[a.id] = u
                self.watch("\(a.id).5h", u.fiveHour)
                self.watch("\(a.id).week", u.week)
                self.watch("\(a.id).fable", u.fable)
                UserDefaults.standard.set(self.watcher.saved, forKey: "lastLimits")
                if let org = u.org { self.state.usage.orgs[a.id] = org.isEmpty ? nil : org; self.saveNames() }
            }
        }
    }

    /// 다시 켰을 때 조회가 끝나기 전에도 이름이 보이게 이 Mac에만 저장한다.
    func saveNames() { UserDefaults.standard.set(state.usage.orgs, forKey: "names") }

    /// 80%, 95%를 넘으면 1분간 깜빡이고, 절반 넘게 쓴 한도가 초기화되면 15초간 축하한다.
    func watch(_ id: String, _ l: Limit?) {
        switch watcher.update(id, l) {
        case .crossed: state.blink[id] = Date() + 60
        case .reset: state.blink[id] = nil; state.celebrateUntil = Date() + 15
        case nil: break
        }
    }

    func refreshStatus() { state.status = sessions.read(dismissed: dismissed) }

    func applicationWillTerminate(_ n: Notification) { logins.values.forEach { $0.terminate() } }

    func frame() {
        let now = Date()
        /// 때가 됐는지. 시계가 뒤로 바뀌어도 멈추지 않는다.
        func due(_ next: inout Date, every t: TimeInterval) -> Bool {
            guard now >= next || next > now + t + 5 else { return false }
            next = now + t - 0.06 // 타이머 오차로 한 박자 밀리지 않게 한다
            return true
        }
        if due(&nextStats, every: 2) { refreshStats() }
        if due(&nextUsage, every: 180) { refreshUsage() }
        guard window.isVisible else { return }
        if due(&nextStatus, every: 1) { refreshStatus(); refreshAfterReset(now) }
        state.now = now
        if state.calling {
            state.stride += 0.3
        } else if !state.asleep {
            // CPU가 바쁠수록 빨리 걷고, 다리도 그만큼 빨리 움직인다(초당 2~8번).
            state.walkerX += max(0.4 + state.stats.cpu * 5, state.wantsAttention ? 3 : 0)
            if state.walkerX > Double(Canvas.width) { state.walkerX = -16 }
            state.stride += min(1, 0.25 + state.stats.cpu * 0.75)
        }
        view.show(state)
        updateTimer()
    }
}

/// --snapshot out.png [demo|empty] : 창 없이 한 장 그려 저장 (디자인 확인용)
func snapshot(_ path: String, _ mode: String?) {
    var s = SceneState()
    // 디자인 확인용: -walker cat -mood sleep|walk|run -status waiting|done|working -celebrate YES
    s.mood = Mood(UserDefaults.standard.string(forKey: "mood").flatMap(Mood.Kind.init) ?? .walk)
    switch UserDefaults.standard.string(forKey: "status") {
    case "waiting": s.status.waiting = 2
    case "done": s.status.done = 1
    case "working": s.status.working = 1
    default: break
    }
    if UserDefaults.standard.bool(forKey: "celebrate") { s.celebrateUntil = .distantFuture }
    if mode == "demo" || mode == "empty" {
        // -demo "claude:2,codex:1,agy:1" -teams NO
        for part in (UserDefaults.standard.string(forKey: "demo") ?? "claude:2,codex:1,agy:1").split(separator: ",") {
            let p = part.split(separator: ":")
            if let k = Account.Kind(rawValue: String(p[0])) { for _ in 0..<(Int(p[1]) ?? 0) { _ = s.accounts.add(k) } }
        }
    }
    if mode == "demo" {
        s.stats = SystemStats(cpu: 0.42, mem: 0.63, down: 12.4e6, up: 384_000)
        let now = Date(), teams = UserDefaults.standard.object(forKey: "teams") == nil || UserDefaults.standard.bool(forKey: "teams")
        func l(_ p: Double, _ t: TimeInterval, age: TimeInterval = 0) -> Limit { Limit(percent: p, resetsAt: now + t, updatedAt: now - age) }
        let names = ["North", "South", "West", "East", "Center"]
        for (i, a) in s.accounts.all.enumerated() {
            if a.kind != .agy, teams { s.usage.orgs[a.id] = "Acme-" + names[i % names.count] }
            switch (a.kind, i) {
            case (.claude, 1): s.usage.values[a.id] = AccountUsage(fiveHour: l(100, -5), week: l(83, 200_000, age: 7200), fable: l(100, 604_700)); s.usage.failures[a.id] = 2
            case (.claude, 3): s.usage.values[a.id] = AccountUsage(needsLogin: true)
            case (.claude, _): s.usage.values[a.id] = AccountUsage(fiveHour: l(34, 9_990), week: l(57, 604_700), fable: l(12, 604_700))
            case (.codex, _): s.usage.values[a.id] = AccountUsage(week: l(81, 90_000))
            case (.agy, _): s.usage.values[a.id] = AccountUsage(week: l(8, 400_000))
            }
        }
    } else if mode != "empty" {
        let sm = SystemSampler(); _ = sm.sample(); Thread.sleep(forTimeInterval: 1)
        s.stats = sm.sample()
        s.accounts = .load()
        for a in s.accounts.shown {
            s.usage.values[a.id] = a.usage()
            s.usage.orgs[a.id] = s.usage.values[a.id]?.org.flatMap { $0.isEmpty ? nil : $0 }
        }
        s.now = Date()
    }
    let ctx = CGContext(data: nil, width: 960, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .none
    ctx.draw(Scene.render(s).image()!, in: CGRect(x: 0, y: 0, width: 960, height: 640))
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: path))
    print("cpu \(s.stats.cpu) mem \(s.stats.mem) down \(s.stats.down) up \(s.stats.up)\n\(s.usage)")
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--snapshot" {
    snapshot(args[2], args.count > 3 ? args[3] : nil)
} else {
    let delegate = App()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
