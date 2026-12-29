import AppKit

// ./test.sh로 실행한다. 임시 홈 폴더에서만 돌고 CLI를 부르지 않는다.
var failures = 0
func check(_ ok: Bool, _ name: String, line: Int = #line) {
    print(ok ? "  ok  " : "FAIL  ", name, ok ? "" : "(line \(line))")
    if !ok { failures += 1 }
}
func section(_ s: String) { print(s) }

let domain = ProcessInfo.processInfo.processName, defaults = UserDefaults.standard, fm = FileManager.default
precondition(domain == "pixeldesk-tests" && home.path.contains("pixeldesk-tests"), "run ./test.sh")
defaults.removePersistentDomain(forName: domain)

func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
func limit(_ p: Double, _ resetIn: TimeInterval, from: Date) -> Limit { Limit(percent: p, resetsAt: from + resetIn, updatedAt: from) }
func accounts(_ claude: Int, _ codex: Int, _ agy: Int) -> AccountList {
    var l = AccountList()
    for (k, n) in [(Account.Kind.claude, claude), (.codex, codex), (.agy, agy)] { for _ in 0..<n { _ = l.add(k) } }
    return l
}
func tool(_ path: String) {
    let u = home.appendingPathComponent(path)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: u.path, contents: Data("#!/bin/sh\nexit 1\n".utf8), attributes: [.posixPermissions: 0o755])
}

section("Claude usage text")
do {
    let now = at("2026-12-29T03:00:00Z") // 서울 12:00
    let u = ClaudeUsageText.parse("""
        Current session: 12% used · resets 3:40pm (Asia/Seoul)
        Current week (all models): 57.5% used · resets Jan 2 at 9am (Asia/Seoul)
        Current week (Fable): 3% used
        """, now: now)
    check(u.fiveHour?.percent == 12 && u.fiveHour?.resetsAt == at("2026-12-29T06:40:00Z"), "time only")
    check(u.week?.percent == 57.5 && u.week?.resetsAt == at("2027-01-02T00:00:00Z"), "date without a year crosses into next year")
    check(u.fable?.percent == 3 && u.fable?.resetsAt == nil, "no reset time")
    let bad = ClaudeUsageText.parse("Please log in", now: now)
    check(bad.limits.isEmpty, "unknown text gives nothing")
}

section("Codex reply")
do {
    func window(_ w: [(Double, Double)]) -> Limit? {
        var r: [String: Any] = [:]
        for (k, v) in zip(["primary", "secondary"], w) { r[k] = ["usedPercent": v.0, "windowDurationMins": v.1, "resetsAt": 1000.0] }
        return CodexReader.parse(["result": ["rateLimits": r]])
    }
    check(window([(1, 300), (2, 10080)])?.percent == 2, "weekly limit wins")
    check(window([(1, 43200)])?.window == "30D" && window([(1, 300)])?.window == "5H", "otherwise the longest one")
    check(window([]) == nil && CodexReader.parse(["error": [:]]) == nil, "nothing on errors")
    func org(_ plan: String) -> String? { CodexReader.org(["result": ["account": ["planType": plan, "workspaceName": "Acme"]]]) }
    check(org("plus") == "" && org("business") == "Acme" && CodexReader.org(["error": [:]]) == nil, "organization only for team plans")
}

section("Names")
do {
    check(Label.make(orgs: ["a": "Acme-North", "b": "Acme-South"]) == ["a": "NORTH", "b": "SOUTH"], "shared first word is dropped")
    check(Label.make(orgs: ["a": "Acme-North"]) == ["a": "ACME NORTH"], "single organization stays whole")
    check(Label.make(orgs: ["a": "Acme", "b": "Acme-South"]) == ["a": "ACME", "b": "ACME SOUTH"], "never drops the whole name")
    check(Label.make(orgs: ["a": "한글"]).isEmpty, "letters the font lacks")
    let l = accounts(12, 1, 0).all
    check(Label.name(l[0], among: l, [:], max: 7) == "CLAUDE1" && Label.name(l[11], among: l, [:], max: 7) == "CLAUD12", "same names are numbered")
    check(Label.name(l[12], among: l, [:], max: 6) == "CODEX", "a single one is not")
}

section("Finding CLIs")
do {
    func find(_ n: String, _ extra: String? = nil) -> String? {
        CLI.find(n, in: CLI.dirs(extra: extra))?.path.replacingOccurrences(of: home.path + "/", with: "")
    }
    check(find("pd-tool") == nil, "missing")
    tool(".nvm/versions/node/v9.1.0/bin/pd-tool"); tool(".nvm/versions/node/v22.3.0/bin/pd-tool")
    check(find("pd-tool") == ".nvm/versions/node/v22.3.0/bin/pd-tool", "newest nvm version")
    tool(".local/bin/pd-tool"); check(find("pd-tool") == ".local/bin/pd-tool", "~/.local/bin first")
    tool("odd/pd-tool"); check(find("pd-tool", "/nope:" + home.path + "/odd") == "odd/pd-tool", "cliPath setting wins")
    try! fm.createDirectory(at: home.appendingPathComponent(".local/bin/pd-dir"), withIntermediateDirectories: true)
    check(find("pd-dir") == nil, "a folder is not a tool")
}

section("Account list")
do {
    for n in ["claude", "codex", "agy"] { tool(".local/bin/" + n) }
    check(AccountList.load().all.map(\.id) == ["claude-1", "codex", "agy"], "first run shows installed tools")
    defaults.removeObject(forKey: "accountList")
    for n in ["zeta", "beta"] {
        try! fm.createDirectory(at: supportDir.appendingPathComponent("accounts/" + n), withIntermediateDirectories: true); usleep(20_000)
    }
    defaults.set(["claude2", "codex"], forKey: "accounts")
    let old = AccountList.load()
    check(old.all.map(\.id) == ["zeta", "beta", "codex", "agy"] && old.hidden == ["zeta", "agy"], "settings of the old version are kept")
    check(AccountList.load() == old, "saved and loaded")
    var l = accounts(1, 1, 1)
    let second = l.add(.codex), url = URL(fileURLWithPath: "/x/codex")
    check(second.env(url)["CODEX_HOME"] == second.dir.path && !second.shared, "second Codex has its own login")
    check(l.of(.codex)[0].shared && !l.canAdd(.agy), "first Codex shares the terminal login; only one agy")
    check(l.add(.claude, taken: ["claude-2"]).id == "claude-3", "used folder names are skipped")
    check(AccountList.parse(["claude/../x", "claude/..", "foo/a", "codex"], hidden: []).all.isEmpty, "unsafe ids are rejected")
}

section("Layout")
do {
    func pages(_ c: Int, _ x: Int, _ a: Int) -> [[Int]] { Scene.pages(accounts(c, x, a).all).map { $0.map(\.accounts.count) } }
    check(pages(2, 1, 1) == [[1, 1, 2]] && pages(1, 1, 1) == [[1, 1, 1]], "narrow only when needed")
    check(pages(4, 0, 0) == [[1, 1, 1], [1]] && pages(0, 0, 0) == [], "pages")
    let complete = (0...9).allSatisfy { c in (0...7).allSatisfy { x in
        let l = accounts(c, x, 1).all
        return Scene.pages(l).flatMap { $0 }.flatMap(\.accounts).sorted { $0.id < $1.id } == l.sorted { $0.id < $1.id }
    } }
    check(complete, "every account appears exactly once")
}

section("Limit alerts")
do {
    let n = Date()
    var w = LimitWatcher()
    check(w.update("a.week", limit(79, 9000, from: n)) == nil && w.update("a.week", limit(80, 9000, from: n)) == .crossed, "at 80%")
    var again = LimitWatcher(saved: w.saved)
    check(again.update("a.week", limit(85, 9000, from: n)) == nil, "not repeated after a restart")
    check(again.update("a.week", limit(95, 9000, from: n)) == .crossed, "at 95%")
    check(again.update("a.week", limit(1, 600_000, from: n)) == .reset, "reset after heavy use")
    check(again.update("a.week", limit(0, 1_300_000, from: n)) == nil, "no celebration after light use")
    check(LimitWatcher(saved: Data("x".utf8)).saved == LimitWatcher().saved, "broken saved data is ignored")
    var u = Usage(); u.failures["a"] = 1
    check(u.failed("a"), "first failure shows when there is no value")
    u.values["a"] = AccountUsage(); check(!u.failed("a"), "one failure is tolerated otherwise")
}

section("Mood")
do {
    var m = Mood()
    for _ in 0..<4 { m.update(cpu: 0.02) }; check(m.kind == .walk, "not asleep yet")
    m.update(cpu: 0.02); check(m.kind == .sleep, "asleep after a quiet while")
    for _ in 0..<8 { m.update(cpu: 1) }; check(m.kind == .run, "runs when busy")
    m.update(cpu: 0.4); check(m.kind == .walk, "walks again")
}

section("Session states")
do {
    let dir = home.appendingPathComponent("sessions-test")
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    func put(_ v: String) {
        let t = dir.appendingPathComponent(".tmp"); try! v.write(to: t, atomically: false, encoding: .utf8)
        rename(t.path, dir.appendingPathComponent("s1").path)
    }
    var c = SessionStatus.Cache()
    func read(_ after: TimeInterval = 0, dismissed: Date = .distantPast) -> SessionStatus { c.read(now: Date() + after, dismissed: dismissed, dir: dir) }
    check(read() == SessionStatus(), "empty")
    put("waiting"); check(read().waiting == 1, "change seen at once")
    check(read(7300).waiting == 0, "waiting expires after two hours")
    put("done"); check(read().done == 1 && read(601).done == 0, "done expires after ten minutes")
    _ = read(); check(read(dismissed: Date() + 1).done == 0, "a click dismisses it")
}

section("Checks after a reset")
do {
    let n = Date(), app = App()
    app.claudeQueue.suspend() // 실제 조회는 하지 않고 요청만 본다
    app.state.accounts = .parse(["claude/a", "claude/b"], hidden: [])
    app.state.usage.values = ["a": AccountUsage(fiveHour: limit(90, 10, from: n), week: limit(5, 9000, from: n)), "b": AccountUsage(fiveHour: limit(9, 500, from: n))]
    app.resetsChecked = n
    var asked: [Int: [String]] = [:]
    for t in 1...60 {
        app.refreshAfterReset(n + Double(t) + 0.5)
        if !app.pending.isEmpty { asked[t] = app.pending.map(\.id); app.pending = [] }
    }
    check(asked == [15: ["a"]], "once, five seconds later, only that account")
    app.holdUntil = n + 520
    app.refreshAfterReset(n + 510); check(app.pending.isEmpty, "waits for the network after waking")
    app.refreshAfterReset(n + 521); check(app.pending.map(\.id) == ["b"], "then catches up")
    app.pending = []; app.refreshAfterReset(n); app.refreshAfterReset(n + 1); check(app.pending.isEmpty, "clock set back")
    app.claudeQueue.resume()
}

section("Drawing")
do {
    let view = PixelView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
    view.layout()
    var s = SceneState()
    s.accounts = accounts(2, 1, 1); s.status.waiting = 1; s.walkerX = 60
    view.show(s)
    func picture(_ draw: (CGContext) -> Void) -> Data {
        let g = CGContext(data: nil, width: 480, height: 320, bitsPerComponent: 8, bytesPerRow: 1920, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        g.interpolationQuality = .none; draw(g)
        return Data(bytes: g.data!, count: 1920 * 320)
    }
    let layered = picture { view.layer!.render(in: $0) }
    let flat = picture { $0.draw(Scene.render(s).image()!, in: CGRect(x: 0, y: 0, width: 480, height: 320)) }
    check(layered == flat, "moving strip lines up with the rest")
    var later = s; later.walkerX += 5; later.stride += 1
    check(Scene.BaseKey(later) == Scene.BaseKey(s) && Scene.base(later) == Scene.base(s), "walking does not redraw the rest")
}

section("Menu")
do {
    let app = App(), menu = NSMenu()
    app.state.accounts = .parse(["claude/a", "codex/codex"], hidden: ["codex"])
    app.state.usage.orgs["a"] = "Acme"
    app.claudeQueue.suspend(); app.codexQueue.suspend()
    func open(_ path: String...) -> NSMenuItem? {
        app.menuNeedsUpdate(menu)
        var items = menu.items, found: NSMenuItem?
        for p in path { found = items.first { $0.title.hasPrefix(p) }; items = found?.submenu?.items ?? [] }
        return found
    }
    func click(_ i: NSMenuItem?) { _ = i?.target?.perform(i!.action!) }
    let show = tr("Show on Widget", "위젯에 표시")
    check(open("Claude (Acme)")?.state == .on && open("Codex")?.state == .off, "check marks and organization")
    click(open("Codex", show)); check(app.state.accounts.hidden.isEmpty && app.pending.map(\.id) == ["codex"], "showing an account checks it")
    click(open("Codex", show)); check(AccountList.load().hidden == ["codex"], "hiding is saved")
    click(open(tr("Character", "캐릭터"), tr("Cat", "고양이"))); check(Walker.selected == .cat, "character")
    app.claudeQueue.resume(); app.codexQueue.resume()
}

section("Pausing")
do {
    defaults.set([String](), forKey: "accountList"); defaults.set("@window", forKey: "screen")
    let app = App()
    app.window.alphaValue = 0
    app.applicationDidFinishLaunching(Notification(name: .init("test")))
    func run(_ t: Double) { RunLoop.main.run(until: Date() + t) }
    run(0.5); check(app.timer?.timeInterval == 0.125, "moves while awake")
    app.nextUsage = .distantPast; app.screensSlept(); check(app.timer == nil, "stops when the screens sleep")
    app.screensWoke(); check(app.timer != nil && app.nextUsage > Date() + 3, "resumes, and gives the network a moment")
    app.window.orderOut(nil); app.updateTimer(); check(app.timer == nil, "stops when hidden")
    app.place(); check(app.timer != nil, "resumes when shown")
    app.state.mood = Mood(.sleep); app.state.status = SessionStatus(); app.state.walkerX = 50
    app.nextStats = Date() + 3; app.nextStatus = Date() + 3
    app.frame(); check(app.timer?.timeInterval == 1, "once a second while asleep")
    app.state.status.waiting = 1; app.frame(); check(app.timer?.timeInterval == 0.125, "a speech bubble wakes it")
    app.timer?.invalidate(); app.window.orderOut(nil)
}

defaults.removePersistentDomain(forName: domain)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
