import AppKit

/// 하기비스 모니터는 macOS에 "HDMI"라는 이름으로 잡힌다. 다른 화면으로 바꾸려면:
/// defaults write local.pixeldesk screen "모니터 이름"
let screenName = UserDefaults.standard.string(forKey: "screen") ?? "HDMI"

final class PixelView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.contentsGravity = .resizeAspect
        layer?.backgroundColor = CGColor(red: 0x12 / 255, green: 0x12 / 255, blue: 0x1F / 255, alpha: 1)
    }
    required init?(coder: NSCoder) { fatalError() }

    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick() }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let view = PixelView(frame: .zero)
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    let sampler = SystemSampler()
    let claudeQueue = DispatchQueue(label: "claude", qos: .utility)
    let codexQueue = DispatchQueue(label: "codex", qos: .utility)
    let statsQueue = DispatchQueue(label: "stats", qos: .utility)
    let agyQueue = DispatchQueue(label: "agy", qos: .utility)
    var state = SceneState()
    var timer: Timer?
    var tick = 0
    var watcher = LimitWatcher()
    var dismissed = Date.distantPast
    var logins: [Service: Process] = [:]

    func applicationDidFinishLaunching(_ n: Notification) {
        window.contentView = view
        buildMenu()
        view.onClick = { [weak self] in self?.dismissed = Date(); self?.refreshStatus() } // 누르면 DONE 말풍선을 치운다
        window.isReleasedWhenClosed = false
        window.level = .statusBar // 이 모니터에 뜨는 메뉴 막대까지 덮는다
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        NotificationCenter.default.addObserver(self, selector: #selector(place),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for (k, v) in UserDefaults.standard.dictionary(forKey: "orgs") as? [String: String] ?? [:] {
            if let s = Service(rawValue: k) { state.usage.orgs[s] = v }
        }
        refreshStats(); refreshUsage()
        place()
        let t = Timer(timeInterval: 0.125, repeats: true) { [weak self] _ in self?.frame() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 모니터가 빠지면 숨고, 다시 꽂으면 돌아온다.
    @objc func place() {
        guard let s = NSScreen.screens.first(where: { $0.localizedName == screenName }) else { window.orderOut(nil); return }
        window.setFrame(s.frame, display: true)
        window.orderFrontRegardless()
    }

    func refreshStats() {
        statsQueue.async {
            let s = self.sampler.sample()
            DispatchQueue.main.async { self.state.stats = s; self.state.mood.update(cpu: s.cpu) }
        }
    }

    /// 실패한 조회는 이전 값을 그대로 두고, 오래되면 화면에서 흐려진다.
    @objc func refreshUsage() { state.shown.forEach(refresh) }

    func queue(_ s: Service) -> DispatchQueue { s == .codex ? codexQueue : s == .agy ? agyQueue : claudeQueue }

    func refresh(_ s: Service) {
        queue(s).async {
            switch s {
            case .claude1, .claude2:
                let u = s.claude!.usage()
                self.finish(s, u != nil, u?.org) {
                    self.state.usage.claude[s.claude!] = u
                    self.watch("\(s.rawValue).5h", u?.fiveHour)
                    self.watch("\(s.rawValue).week", u?.week)
                    self.watch("\(s.rawValue).fable", u?.fable)
                }
            case .codex:
                let u = CodexReader.usage()
                self.finish(s, u != nil, u?.org) { self.state.usage.codex = u!; self.watch(s.rawValue, u?.limit) }
            case .agy:
                let u = AgyReader.usage()
                self.finish(s, u != nil, u?.org) { self.state.usage.agy = u!; self.watch(s.rawValue, u?.limit) }
            }
        }
    }

    func finish(_ s: Service, _ ok: Bool, _ org: String?, _ apply: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.state.usage.failures[s] = ok ? 0 : self.state.usage.failures[s, default: 0] + 1
            guard self.state.shown.contains(s) else { return } // 조회 중에 끈 계정
            if ok { apply() }
            if let org {
                self.state.usage.orgs[s] = org.isEmpty ? nil : org
                // 다시 켰을 때 조회가 끝나기 전에도 이름이 보이게 이 Mac에만 저장한다.
                UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: self.state.usage.orgs.map { ($0.rawValue, $1) }), forKey: "orgs")
            }
        }
    }

    /// 80%, 95%를 넘으면 1분간 깜빡이고, 절반 넘게 쓴 한도가 초기화되면 15초간 축하한다.
    func watch(_ id: String, _ l: Limit?) {
        switch watcher.update(id, l) {
        case .crossed: state.blink[id] = Date() + 60
        case .reset: state.blink[id] = nil; state.celebrateUntil = Date() + 15
        case nil: break
        }
    }

    func refreshStatus() { state.status = SessionStatus.read(dismissed: dismissed) }

    /// 화면에 값이 나오고 있으면 로그인된 것으로 본다.
    func showsValue(_ s: Service) -> Bool {
        switch s {
        case .claude1, .claude2: return state.usage.claude[s.claude!].map { !$0.needsLogin } ?? false
        case .codex: return state.usage.codex.limit != nil
        case .agy: return state.usage.agy.limit != nil
        }
    }

    func buildMenu() {
        let m = NSMenu()
        m.delegate = self
        for s in Service.allCases {
            let i = m.addItem(withTitle: "", action: #selector(login(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = s.rawValue
        }
        m.addItem(.separator())
        let accounts = NSMenu()
        accounts.delegate = self
        for s in Service.allCases {
            let i = accounts.addItem(withTitle: "", action: #selector(toggleAccount(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = s.rawValue
        }
        m.addItem(withTitle: "표시할 계정", action: nil, keyEquivalent: "").submenu = accounts
        let walkers = NSMenu()
        walkers.delegate = self
        for w in Walker.allCases {
            let i = walkers.addItem(withTitle: w.title, action: #selector(chooseWalker(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = w.rawValue
        }
        m.addItem(withTitle: "캐릭터", action: nil, keyEquivalent: "").submenu = walkers
        m.addItem(withTitle: "지금 새로고침", action: #selector(refreshUsage), keyEquivalent: "").target = self
        m.addItem(withTitle: "PixelDesk 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        view.menu = m
    }

    /// 조직 이름을 붙이고, 로그인된 서비스와 고른 캐릭터에 체크 표시
    func menuNeedsUpdate(_ m: NSMenu) {
        for i in m.items {
            guard let id = i.representedObject as? String else { continue }
            if let s = Service(rawValue: id) {
                let name = s.title + (state.usage.orgs[s].map { " (\($0))" } ?? ""), toggle = i.action == #selector(toggleAccount(_:))
                i.title = toggle ? name : name + " 로그인…"
                i.state = (toggle ? state.shown.contains(s) : showsValue(s)) ? .on : .off
            }
            if let w = Walker(rawValue: id) { i.state = w == state.walker ? .on : .off }
        }
    }

    @objc func toggleAccount(_ item: NSMenuItem) {
        guard let s = (item.representedObject as? String).flatMap(Service.init) else { return }
        show(s, !state.shown.contains(s))
    }

    /// 끈 계정은 조회하지 않고, 켜면 바로 조회한다.
    func show(_ s: Service, _ on: Bool) {
        if on { state.shown.insert(s) } else { state.shown.remove(s) }
        Service.shown = state.shown
        if on { state.usage.failures[s] = 0; refresh(s) }
    }

    @objc func chooseWalker(_ item: NSMenuItem) {
        guard let w = (item.representedObject as? String).flatMap(Walker.init) else { return }
        Walker.selected = w
        state.walker = w
    }

    @objc func login(_ item: NSMenuItem) {
        guard let s = (item.representedObject as? String).flatMap(Service.init) else { return }
        if showsValue(s) {
            let al = NSAlert()
            al.messageText = "\(s.title)에 이미 로그인되어 있습니다"
            al.informativeText = s.claude == nil ? "다시 로그인하면 터미널에서 쓰는 \(s.title) 계정도 함께 바뀝니다." : "다시 로그인할까요?"
            al.addButton(withTitle: "취소"); al.addButton(withTitle: "다시 로그인")
            NSApp.activate(ignoringOtherApps: true)
            guard al.runModal() == .alertSecondButtonReturn else { return }
        }
        logins[s]?.terminate()
        let p = s.loginProcess()
        logins[s] = p
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.logins[s] === p else { return } // 다시 누른 경우 이전 시도는 무시
                self.logins[s] = nil
                self.finishLogin(s)
            }
        }
        do { try p.run() } catch { logins[s] = nil; alert("로그인을 시작하지 못했습니다", error.localizedDescription) }
    }

    func finishLogin(_ s: Service) {
        queue(s).async {
            var problem: String?
            if let a = s.claude {
                let me = a.status()
                if me?.signedIn != true { problem = "로그인이 완료되지 않았습니다. 다시 시도해 주세요." }
                else if ClaudeAccount.allCases.contains(where: { $0 != a && $0.status()?.identity == me?.identity }) {
                    problem = "두 칸이 같은 계정입니다. 다른 계정을 보려면 브라우저에서 계정이나 조직을 바꾼 뒤 다시 로그인해 주세요."
                }
            } else if s.signedIn() == false { problem = "로그인이 완료되지 않았습니다. 다시 시도해 주세요." }
            DispatchQueue.main.async {
                // 로그인한 계정은 꺼져 있었더라도 보여준다.
                if problem == nil { self.show(s, true) } else if self.state.shown.contains(s) { self.refresh(s) }
                if let problem { self.alert("\(s.title) 로그인을 확인해 주세요", problem) }
            }
        }
    }

    func alert(_ title: String, _ text: String) {
        let al = NSAlert(); al.messageText = title; al.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        al.runModal()
    }

    func applicationWillTerminate(_ n: Notification) { logins.values.forEach { $0.terminate() } }

    func frame() {
        tick += 1
        if tick % 16 == 0 { refreshStats() }     // 2초
        if tick % 1440 == 0 { refreshUsage() }    // 3분
        guard window.isVisible else { return }
        if tick % 8 == 0 { refreshStatus() }      // 1초
        state.now = Date()
        if state.calling {
            state.stride += 0.3
        } else if !state.asleep {
            // CPU가 바쁠수록 빨리 걷고, 다리도 그만큼 빨리 움직인다(초당 2~8번).
            state.walkerX += max(0.4 + state.stats.cpu * 5, state.wantsAttention ? 3 : 0)
            if state.walkerX > Double(Canvas.width) { state.walkerX = -16 }
            state.stride += min(1, 0.25 + state.stats.cpu * 0.75)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.layer?.contents = Scene.render(state).image()
        CATransaction.commit()
    }
}

/// --snapshot out.png [demo|empty] : 창 없이 한 장 그려 저장 (디자인 확인용)
func snapshot(_ path: String, _ mode: String?) {
    var s = SceneState()
    // 디자인 확인용: -walker cat -mood sleep|walk|run -status waiting|done|working -celebrate YES -accounts '(claude1,codex)'
    s.mood = Mood(UserDefaults.standard.string(forKey: "mood").flatMap(Mood.Kind.init) ?? .walk)
    switch UserDefaults.standard.string(forKey: "status") {
    case "waiting": s.status.waiting = 2
    case "done": s.status.done = 1
    case "working": s.status.working = 1
    default: break
    }
    if UserDefaults.standard.bool(forKey: "celebrate") { s.celebrateUntil = .distantFuture }
    if mode == "demo" {
        s.stats = SystemStats(cpu: 1, mem: 0.63, down: 123.4e6, up: 999_400)
        let now = Date()
        func l(_ p: Double, _ t: TimeInterval, age: TimeInterval = 0, _ w: String = "") -> Limit {
            Limit(percent: p, resetsAt: now + t, updatedAt: now - age, window: w)
        }
        s.usage = Usage(claude: [.claude1: ClaudeUsage(fiveHour: l(100, 17_990), week: l(57, 604_700), fable: l(100, 604_700)),
                                 .claude2: ClaudeUsage(fiveHour: l(88, -5), week: l(100, 200_000, age: 7200))],
                        codex: SingleUsage(limit: l(81, 90_000)), agy: SingleUsage(needsLogin: true), failures: [.claude2: 2],
                        orgs: [.claude1: "Acme-North", .claude2: "Acme-South", .codex: "Acme-West"])
    } else if mode != "empty" {
        let sm = SystemSampler(); _ = sm.sample(); Thread.sleep(forTimeInterval: 1)
        s.stats = sm.sample(); 
        for a in ClaudeAccount.allCases where s.shown.contains(Service(rawValue: a.rawValue)!) { s.usage.claude[a] = a.usage() }
        if s.shown.contains(.codex) { s.usage.codex = CodexReader.usage() ?? SingleUsage() }
        if s.shown.contains(.agy) { s.usage.agy = AgyReader.usage() ?? SingleUsage() }
        s.now = Date()
        for a in ClaudeAccount.allCases { s.usage.orgs[Service(rawValue: a.rawValue)!] = s.usage.claude[a]?.org }
        s.usage.orgs[.codex] = s.usage.codex.org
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
