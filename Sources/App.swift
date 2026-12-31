import AppKit
import Network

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

    static func connected(_ name: String) -> Bool { NSScreen.screens.contains { $0.localizedName == name } }

    /// 고를 수 있는 모니터. 빠져 있어도 고른 모니터는 보여준다.
    static var names: [String] {
        var n: [String] = []
        for s in NSScreen.screens.map(\.localizedName) + [screen].compactMap({ $0 }) where !n.contains(s) { n.append(s) }
        return n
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
        night.backgroundColor = .black; night.opacity = 0
        layer?.addSublayer(night)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 캐릭터가 움직이는 띠(stage)를 나머지 화면(base) 위에 겹쳐, 움직일 때 그 띠만 바꾼다.
    private let base = CALayer(), stage = CALayer()
    /// 밤에 화면 전체를 덮는 검은 막. 그림을 다시 그리지 않는다.
    private let night = CALayer()
    var shade = 0.0 { didSet { if shade != oldValue { night.opacity = Float(shade) } } }
    private var baseKey: Scene.BaseKey?, stageCanvas: Canvas?

    /// 도트 크기가 모두 같도록 화면 픽셀의 정수 배로만 키우고 가운데에 둔다.
    static func fit(_ size: CGSize, backing: CGFloat) -> (Layout, CGRect) {
        let w = size.width * backing, h = size.height * backing, (l, k) = Layout.fit(w, h)
        let fw = CGFloat(l.width) * k, fh = CGFloat(l.height) * k
        return (l, CGRect(x: floor((w - fw) / 2) / backing, y: floor((h - fh) / 2) / backing, width: fw / backing, height: fh / backing))
    }

    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }

    override func layout() {
        super.layout()
        let (l, f) = PixelView.fit(bounds.size, backing: window?.backingScaleFactor ?? 1)
        let k = f.width / CGFloat(l.width), size = f.size, o = f.origin
        fitted = l
        CATransaction.begin(); CATransaction.setDisableActions(true)
        night.frame = bounds
        base.frame = CGRect(origin: o, size: size)
        stage.frame = CGRect(x: o.x, y: o.y + CGFloat(l.height - l.stage - Scene.stage.count) * k,
                             width: size.width, height: CGFloat(Scene.stage.count) * k)
        CATransaction.commit()
    }

    /// 지금 크기에 맞는 배치
    private(set) var fitted = Layout.normal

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
    /// 서비스마다 한 번에 하나씩 조회한다.
    let queues = Dictionary(uniqueKeysWithValues: Account.Kind.allCases.map { ($0, DispatchQueue(label: $0.rawValue, qos: .utility)) })
    let statsQueue = DispatchQueue(label: "stats", qos: .utility)
    var state = SceneState()
    var demo = false
    /// 화면에 그릴 상태
    var shown: SceneState { demo ? Demo.scene(state) : state }
    var timer: Timer?
    var resting = false, screensAsleep = false
    var nextStats = Date.distantPast, nextNetwork = Date.distantPast, nextUsage = Date.distantPast, nextStatus = Date.distantPast
    var sessions = SessionStatus.Cache()
    var watcher = LimitWatcher(saved: UserDefaults.standard.data(forKey: "lastLimits"))
    var resetsChecked = Date(), holdUntil = Date.distantPast
    var dismissed = Date.distantPast
    var night = Night.load(), nightPreview = Date.distantPast
    var pending: Set<Account> = [], checked: [String: Date] = [:]
    /// 숫자가 그대로였던 조회가 이어진 횟수
    var unchanged: [String: Int] = [:]
    var logins: [Account: Process] = [:], expired: Set<Account> = []
    /// 마지막 조회가 실패한 이유. 메뉴에서 보여준다.
    var problems: [String: String] = [:]
    let network = NWPathMonitor()
    var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        window.contentView = view
        network.start(queue: statsQueue)
        let firstRun = UserDefaults.standard.object(forKey: "accountList") == nil
        state.accounts = .load()
        view.menu = contextMenu(); NSApp.mainMenu = mainMenu()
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
        syncHooks()
        if firstRun { openSettings(.accounts) }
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
        let s = shown, rest = s.asleep && !s.blinking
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

    /// 켜져 있는 앱을 다시 열면 설정 창을 띄운다. 모니터가 빠져 위젯이 숨어 있을 때도 여기서 바꿀 수 있다.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings(window.isVisible ? nil : .general)
        return false
    }

    func refreshStats() {
        // 네트워크 측정은 외부 도구를 실행해 앱의 다른 일보다 무겁다. 오가는 것이 거의 없으면 6초에 한 번만 잰다.
        let items = Set(state.items.compactMap { $0 })
        let now = Date(), network = now >= nextNetwork || nextNetwork > now + 7
        if network { nextNetwork = now + (state.stats.down + state.stats.up < 100_000 ? 5.9 : resting ? 3.9 : 1.9) }
        statsQueue.async {
            let s = self.sampler.sample(items, network: network)
            DispatchQueue.main.async { self.state.stats = s; self.state.mood.update(cpu: s.cpu); self.settings?.model.changed() }
        }
    }

    /// 실패한 조회는 이전 값을 그대로 두고, 오래되면 화면에서 흐려진다.
    @objc func refreshUsage() { state.accounts.shown.forEach(refresh) }

    /// 조회할 때마다 CLI가 CPU를 0.2~0.5초 쓴다. 숫자가 그대로인 계정은 간격을 2배, 3배로 늘리고, 바뀌면 바로 되돌린다.
    /// 화면에서 흐려지기 전(간격의 5배)에는 반드시 다시 본다.
    func interval(_ a: Account) -> TimeInterval {
        min(a.kind.interval * Double(1 + min(2, unchanged[a.id, default: 0])), max(a.kind.interval, 900))
    }

    /// 간격이 지난 계정만. 실패했거나 로그인이 필요하면 3분마다 다시 본다.
    func refreshDue(_ now: Date = Date()) {
        for a in state.accounts.shown {
            let v = state.usage.values[a.id], fine = v != nil && v?.needsLogin == false && v?.missingCLI == false && state.usage.failures[a.id, default: 0] == 0
            let age = checked[a.id].map { now.timeIntervalSince($0) } ?? .infinity
            if age < 0 || age >= (fine ? interval(a) : 180) - 10 { refresh(a) }
        }
    }

    func queue(_ a: Account) -> DispatchQueue { queues[a.kind]! }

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

    func reason(_ e: Error) -> String {
        if network.currentPath.status == .unsatisfied { return tr("No internet connection", "인터넷에 연결되어 있지 않음") }
        return (e as? Failure)?.text ?? e.localizedDescription
    }

    func refresh(_ a: Account) {
        guard pending.insert(a).inserted else { return } // 계정이 많아 느리면 조회가 쌓이지 않게 한다
        checked[a.id] = Date()
        let last = state.usage.values[a.id], known = last?.week != nil || last?.fiveHour != nil ? last?.org : nil
        queue(a).async {
            let result = Result { try a.usage(knownOrg: known) }
            DispatchQueue.main.async {
                self.pending.remove(a)
                defer { self.settings?.model.changed() }
                guard self.state.accounts.shown.contains(a) else { return } // 조회 중에 숨기거나 제거한 계정
                guard case .success(let u) = result else {
                    self.state.usage.failures[a.id, default: 0] += 1
                    if case .failure(let e) = result { self.problems[a.id] = self.reason(e) }
                    return
                }
                self.problems[a.id] = nil
                self.state.usage.failures[a.id] = 0
                self.unchanged[a.id] = last?.limits.map(\.percent) == u.limits.map(\.percent) && last?.main?.limit.amount == u.main?.limit.amount ? self.unchanged[a.id, default: 0] + 1 : 0
                self.state.usage.values[a.id] = u
                // 터미널에서 다른 계정으로 바꾸면 이전 계정의 한도와 비교하지 않는다.
                if let org = u.org, let old = last?.org, org != old { self.watcher.forget(a.id) }
                self.watch(a, "5h", u.fiveHour)
                self.watch(a, "week", u.week)
                self.watch(a, "fable", u.fable)
                UserDefaults.standard.set(self.watcher.saved, forKey: "lastLimits")
                if let org = u.org { self.state.usage.orgs[a.id] = org.isEmpty ? nil : org; self.saveNames() }
            }
        }
    }

    /// 다시 켰을 때 조회가 끝나기 전에도 이름이 보이게 이 Mac에만 저장한다.
    func saveNames() { UserDefaults.standard.set(state.usage.orgs, forKey: "names") }

    /// 80%, 95%를 넘으면 1분간 깜빡이고, 절반 넘게 쓴 한도가 초기화되면 15초간 축하한다.
    func watch(_ a: Account, _ kind: String, _ l: Limit?) {
        let id = "\(a.id).\(kind)", event = watcher.update(id, l)
        if let event, let l {
            let org = state.usage.orgs[a.id].map { " · \($0)" } ?? ""
            Notify.send(id, Notify.text(event, account: state.accounts.title(a) + (state.accounts.aliases[a.id] == nil ? org : ""), kind: kind, l))
        }
        switch event {
        case .crossed: state.blink[id] = Date() + 60
        case .reset: state.blink[id] = nil; state.celebrateUntil = Date() + 15
        case nil: break
        }
    }

    func refreshStatus() {
        func working() -> Set<Account.Kind> { Set(state.status.crew.filter { $0.state == .working }.map(\.kind)) }
        let before = working()
        state.status = sessions.read(dismissed: dismissed)
        // 일을 시작한 서비스의 계정은 다시 자주 본다.
        for k in working().subtracting(before) { state.accounts.of(k).forEach { unchanged[$0.id] = 0 } }
    }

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
        if due(&nextUsage, every: 60) { refreshDue(now) }
        guard window.isVisible else { return }
        if due(&nextStatus, every: 1) { refreshStatus(); refreshAfterReset(now) }
        state.now = now
        if view.needsLayout { view.layoutSubtreeIfNeeded() }
        if state.layout != view.fitted { state.layout = view.fitted }
        let s = shown
        if !s.crew.isEmpty {
            // 바쁠수록 빨리 걷는다. 자리를 나눈 뒤라 한 마리일 때보다 천천히 움직인다.
            let speed = 0.25 + s.stats.cpu * 2
            if state.actors.isEmpty { state.actors[s.crew[0].id] = Crew.Actor(x: state.walkerX, left: false) } // 혼자 걷던 캐릭터가 첫 자리로 간다
            state.pace += speed; state.stride += s.wantsAttention ? 0.3 : min(1, 0.25 + s.stats.cpu * 0.75)
            state.actors = Crew.step(state.actors, Crew.places(s.crew, width: s.layout.width, pace: state.pace), speed: speed)
        } else if s.calling {
            state.stride += 0.3
        } else if !s.asleep {
            // CPU가 바쁠수록 빨리 걷고, 다리도 그만큼 빨리 움직인다(초당 2~8번).
            state.walkerX += max(0.4 + s.stats.cpu * 5, s.wantsAttention ? 3 : 0)
            if state.walkerX > Double(s.layout.width) { state.walkerX = -16 }
            state.stride += min(1, 0.25 + s.stats.cpu * 0.75)
        }
        if s.crew.isEmpty, !state.actors.isEmpty {
            // 하나만 남으면 그 자리에서 이어서 걷는다.
            if let a = s.status.crew.first.flatMap({ state.actors[$0.id] }) { state.walkerX = a.x }
            state.actors = [:]
        }
        view.shade = now < nightPreview ? 1 - night.brightness : night.shade(now)
        view.show(shown)
        updateTimer()
    }
}
