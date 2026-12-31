import AppKit

setvbuf(stdout, nil, _IONBF, 0) // 중간에 멈춰도 어디까지 했는지 보인다

// ./test.sh로 실행한다. 임시 홈 폴더에서만 돌고 CLI를 부르지 않는다.
var failures = 0
func check(_ ok: Bool, _ name: String, line: Int = #line) {
    print(ok ? "  ok  " : "FAIL  ", name, ok ? "" : "(line \(line))")
    if !ok { failures += 1 }
}
func section(_ s: String) { print(s) }
/// 설정 창은 닫은 뒤에도 잠깐 앱을 찾으므로, 실제처럼 끝까지 살려 둔다.
var apps: [App] = []

let domain = ProcessInfo.processInfo.processName, defaults = UserDefaults.standard, fm = FileManager.default
precondition(domain == "pixeldesk-tests" && home.path.contains("pixeldesk-tests"), "run ./test.sh")
defaults.removePersistentDomain(forName: domain)

func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
func limit(_ p: Double, _ resetIn: TimeInterval, from: Date) -> Limit { Limit(percent: p, resetsAt: from + resetIn, updatedAt: from) }
func accounts(_ claude: Int, _ codex: Int, _ agy: Int) -> AccountList {
    var l = AccountList()
    for (k, n) in [(Account.Kind.claude, claude), (.codex, codex), (.agy, agy)] { for _ in 0..<n { _ = l.add(k, shared: k != .claude && l.of(k).isEmpty) } }
    return l
}
func tool(_ path: String, _ script: String = "exit 1") {
    let u = home.appendingPathComponent(path)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: u.path, contents: Data("#!/bin/sh\n\(script)\n".utf8), attributes: [.posixPermissions: 0o755])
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
    check(AccountList.load().all.map(\.id) == ["claude", "codex", "agy"], "first run shows the terminal logins")
    defaults.removeObject(forKey: "accountList")
    for n in ["zeta", "beta"] {
        try! fm.createDirectory(at: supportDir.appendingPathComponent("accounts/" + n), withIntermediateDirectories: true); usleep(20_000)
    }
    defaults.set(["claude2", "codex"], forKey: "accounts")
    let old = AccountList.load()
    check(old.all.map(\.id) == ["zeta", "beta", "codex", "agy"] && old.hidden == ["zeta", "agy"], "settings of the old version are kept")
    check(AccountList.load() == old, "saved and loaded")
    var l = accounts(1, 1, 1)
    let second = l.add(.codex, shared: false), url = URL(fileURLWithPath: "/x/codex")
    check(second.env(url)["CODEX_HOME"] == second.dir.path && !second.shared, "second Codex has its own login")
    check(l.add(.claude, shared: false, taken: ["claude-2"]).id == "claude-3", "used folder names are skipped")
    var none = AccountList()
    check(Account.Kind.allCases.filter { !none.canAdd($0, shared: true) } == [.deepseek], "every service with a CLI can use the terminal login")
    check(Account.Kind.allCases.filter { none.canAdd($0, shared: false) } == [.claude, .codex, .deepseek, .minimax], "the others keep only one login")
    for k in Account.Kind.allCases where !k.usesKey {
        let a = none.add(k, shared: true), e = a.env(url)
        check(a.shared && !none.canAdd(k, shared: true) && e["CLAUDE_CONFIG_DIR"] == nil && e["CODEX_HOME"] == nil && e["MMX_CONFIG_DIR"] == nil && (k.loginInTerminal || a.workDir == home), "\(k): one terminal login, in its usual place")
    }
    let own = none.add(.claude, shared: false); check(own.env(url)["CLAUDE_CONFIG_DIR"] == own.dir.path && !own.shared, "separate Claude login")
    check(AccountList.parse(["claude/../x", "claude/..", "foo/a", "codex"], hidden: []).all.isEmpty, "unsafe ids are rejected")
}

section("Running CLIs")
do {
    func run(_ script: String, _ t: TimeInterval = 5) -> (Result<String, Error>, TimeInterval) {
        let a = Date()
        let r = Result { String(decoding: try runTool(URL(fileURLWithPath: "/bin/sh"), ["-c", script], timeout: t), as: UTF8.self) }
        return (r, Date().timeIntervalSince(a))
    }
    func failure(_ r: Result<String, Error>) -> Failure? { if case .failure(let e) = r { return e as? Failure }; return nil }
    check((try? run("echo hi").0.get()) == "hi\n" && failure(run("exit 3").0) == .exit(3), "output and exit code")
    let slow = run("exec sleep 20", 0.5); check(failure(slow.0) == .timeout && slow.1 < 2, "stops at the time limit")
    let stubborn = run("trap '' TERM; sleep 20; sleep 20", 0.5); check(failure(stubborn.0) == .timeout && stubborn.1 < 5, "forces a tool that ignores the stop signal")

    let a = Account(kind: .claude, id: "claude-1")
    let good = "case \"$1\" in auth) echo '{\"loggedIn\":true,\"subscriptionType\":\"team\",\"orgName\":\"Acme\"}';; *) echo '{\"result\":\"Current session: 7% used\"}';; esac"
    tool(".local/bin/claude", good)
    let first = try? a.usage(); check(first?.fiveHour?.percent == 7 && first?.org == "Acme", "Claude usage with organization")
    tool(".local/bin/claude", "case \"$1\" in auth) exit 9;; *) echo '{\"result\":\"Current session: 8% used\"}';; esac")
    check((try? a.usage(knownOrg: "Acme"))?.fiveHour?.percent == 8, "login check is skipped when known")
    tool(".local/bin/claude", "case \"$1\" in auth) echo '{\"loggedIn\":false}';; *) exit 1;; esac")
    check((try? a.usage(knownOrg: "Acme"))?.needsLogin == true, "logged out is noticed")
    tool(".local/bin/claude", "case \"$1\" in auth) echo '{\"loggedIn\":true}';; *) echo '{\"result\":\"oops\"}';; esac")
    check(failure(Result { _ = try a.usage(knownOrg: ""); return "" }) == .format, "changed output has its own reason")

    App.loginLimit = 0.5
    tool(".local/bin/claude", "case \"$2\" in login) exec sleep 30;; *) exit 1;; esac")
    let app = App(); app.state.accounts = .parse(["claude/claude-1"], hidden: [])
    app.startLogin(a); let p = app.logins[a]!
    RunLoop.main.run(until: Date() + 0.2); check(p.isRunning, "login waits for the browser")
    RunLoop.main.run(until: Date() + 1.5); check(!p.isRunning && app.logins.isEmpty && app.expired.isEmpty, "abandoned login is closed quietly")
    app.problems["claude-1"] = "why"; check(app.status(a).text == "why", "reason is shown in settings")
    App.loginLimit = 600; tool(".local/bin/claude")
}

section("Adding accounts")
do {
    func wait(_ done: () -> Bool) { let end = Date() + 8; while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.05) } }
    let mark = home.appendingPathComponent("signed-in"), log = home.appendingPathComponent("logins")
    // 세 CLI 모두: 로그인하면 표시 파일이 생기고, 그 뒤에는 로그인된 것으로 답한다.
    let script = """
    f="$HOME/signed-in-$(basename "$0")"
    case "$*" in
      "auth status") [ -f "$f" ] && echo '{"loggedIn":true,"orgId":"o","email":"m"}' || echo '{"loggedIn":false}';;
      "login status"|"login --status") [ -f "$f" ];;
      "auth login --claudeai"|"login") touch "$f"; echo "$(basename "$0")" >> "$HOME/logins";;
      *) exit 1;;
    esac
    """
    for k in [Account.Kind.claude, .codex, .agy] {
        tool(".local/bin/" + k.rawValue, script)
        let app = App(); app.state.accounts = AccountList()
        let a = app.add(k, shared: true)!
        wait { fm.fileExists(atPath: mark.path + "-" + k.rawValue) && app.logins.isEmpty }
        check(a.shared && app.logins.isEmpty && fm.fileExists(atPath: mark.path + "-" + k.rawValue), "\(k): logs in when the terminal is logged out")
        check(app.add(k, shared: true) == nil && app.state.accounts.all == [a], "\(k): the terminal login is added once")
        app.removeNow(a); check(fm.fileExists(atPath: mark.path + "-" + k.rawValue), "\(k): removing keeps the terminal login")
        _ = app.add(k, shared: true); RunLoop.main.run(until: Date() + 0.7)
        check(app.logins.isEmpty, "\(k): nothing to do when already logged in")
    }
    let count = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").count
    check(count == 3, "each service logged in exactly once")
    check(CodexReader.identity(["result": ["account": ["email": "m", "workspaceName": "Acme"]]]) == "Acme m" && CodexReader.identity([:]) == "", "Codex accounts can be compared")
    for k in Account.Kind.allCases where !k.usesKey { tool(".local/bin/" + k.command) }
}

section("Unfinished logins and switched accounts")
do {
    func wait(_ done: () -> Bool) { let end = Date() + 8; while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.05) } }
    let out = "case \"$2\" in login) exec sleep 30;; status) echo '{\"loggedIn\":false}';; *) exit 1;; esac"
    for shared in [true, false] {
        tool(".local/bin/claude", out)
        let app = App(); app.state.accounts = AccountList(); app.state.accounts.save()
        let a = app.add(.claude, shared: shared)!
        wait { app.logins[a] != nil }
        check(app.state.accounts.shown.isEmpty && AccountList.load().all.isEmpty, "shared \(shared): not on the widget or saved before login")
        app.cancelLogin(a); wait { app.state.accounts.all.isEmpty }; if !shared { wait { !fm.fileExists(atPath: a.dir.path) } }
        check(app.state.accounts.all.isEmpty && app.state.accounts.fresh.isEmpty && !fm.fileExists(atPath: a.dir.path), "shared \(shared): cancelled account is gone")
    }
    // 이미 쓰던 계정은 다시 로그인하다 취소해도 남는다.
    tool(".local/bin/claude", out)
    let app = App(); app.state.accounts = .parse(["claude/claude-1"], hidden: []); let old = app.state.accounts.all[0]
    app.startLogin(old); app.cancelLogin(old); wait { app.logins.isEmpty }; RunLoop.main.run(until: Date() + 0.5)
    check(app.state.accounts.all == [old], "an existing account stays after a cancelled login")

    func org(_ o: String, _ p: Int) { tool(".local/bin/claude", "case \"$1\" in auth) echo '{\"loggedIn\":true,\"subscriptionType\":\"team\",\"orgName\":\"\(o)\"}';; *) echo '{\"result\":\"Current session: \(p)% used\"}';; esac") }
    org("Acme-One", 70); let t = app.add(.claude, shared: true)!; wait { app.state.usage.orgs[t.id] != nil }
    check(app.state.accounts.shown.contains(t) && AccountList.load().all.contains(t), "shown and saved once logged in")
    org("Acme-Two", 5); app.refresh(t); wait { app.state.usage.orgs[t.id] == "Acme-Two" }
    check(app.state.usage.orgs[t.id] == "Acme-Two", "a terminal account switched outside the app gets its new name")
    check(!app.state.celebrating, "the other account's lower usage is not a reset")
    tool(".local/bin/claude")
}

section("Night and notifications")
do {
    var n = Night(); var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    check([1320, 1439, 0, 419].allSatisfy(n.covers) && ![420, 1319, 720].contains(where: n.covers), "across midnight")
    n.from = 60; n.to = 120; check(n.covers(60) && !n.covers(120) && !n.covers(0), "within a day")
    n.to = 60; check((0..<1440).allSatisfy(n.covers), "same start and end is all day")
    let one = Date(timeIntervalSince1970: 3600); check(n.shade(one, calendar: utc) == 0, "off by default")
    n.on = true; n.brightness = 0.25; check(n.shade(one, calendar: utc) == 0.75, "shade")
    n.save(); check(Night.load() == n, "saved"); defaults.set(9999, forKey: "nightFrom"); defaults.set(0.0, forKey: "nightBrightness")
    check(Night.load().from == 1320 && Night.load().brightness == 0.1, "broken values never make the screen black")
    for k in ["night", "nightFrom", "nightTo", "nightBrightness"] { defaults.removeObject(forKey: k) }

    let now = Date(), l = Limit(percent: 80.4, resetsAt: now + 2 * 86400 + 7 * 3600 + 5, updatedAt: now, window: "WEEK")
    let t = Notify.text(.crossed, account: "Claude 1", kind: "week", l, now: now)
    check(t.title == "Claude 1" && t.body.contains("80%") && t.body.contains("2") && t.body.contains("7"), "limit text: \(t.body)")
    check(!Notify.text(.reset, account: "a", kind: "5h", l, now: now).body.contains("%") && !Notify.on, "reset text; off by default")
}

section("Aliases")
do {
    let app = App(), l = accounts(2, 0, 0); app.state.accounts = l
    check(app.setAlias(l.all[0], "my_work") && l.all.count == 2, "accepted")
    check(Label.name(l.all[0], among: l.all, [:], aliases: app.state.accounts.aliases, max: 7) == "MY-WORK", "shown instead of the automatic name")
    check(Label.name(l.all[1], among: l.all, [:], aliases: app.state.accounts.aliases, max: 7) == "CLAUDE", "the other one needs no number now")
    check(AccountList.load().aliases == ["claude-1": "MY-WORK"], "saved")
    check(!app.setAlias(l.all[0], "한글") && app.state.accounts.aliases.count == 1, "letters the font lacks are refused")
    check(app.setAlias(l.all[0], " ") && app.state.accounts.aliases.isEmpty, "empty goes back to automatic")
}

section("Speech bubble")
do {
    func text(_ waiting: [String], _ done: [String] = [], _ t: TimeInterval = 0) -> String {
        Scene.bubbleText(SessionStatus(waiting: waiting.count, done: done.count, waitingNames: waiting, doneNames: done), Date(timeIntervalSinceReferenceDate: t))
    }
    check(text(["WEB"]) == "OK? WEB" && text([], ["WEB"]) == "DONE! WEB" && text([""]) == "OK?", "project name")
    check(text(["WEB", "API"]) == "OK? WEB 1/2" && text(["WEB", "API"], [], 3) == "OK? API 2/2", "takes turns")
    let long = String(repeating: "W", count: 40)
    check([text([long]), text([], [long]), text([long, long]), text([], Array(repeating: long, count: 12))].allSatisfy { $0.count <= 16 }, "never too long")
    // 캐릭터가 멈출 수 있는 모든 자리에서 말풍선이 화면 안에 들어가야 한다.
    var s = SceneState(); s.status = SessionStatus(waiting: 1, waitingNames: [long])
    let inside = (8...216).allSatisfy { x in
        s.walkerX = Double(x); let c = Scene.walker(s), row = 2 * Canvas.width
        return c.px[row] == c.px[0] && c.px[row + Canvas.width - 1] == c.px[0]
    }
    check(inside, "fits wherever the mascot stands")
}

section("One character per session")
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), fm = FileManager.default
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var seats: [String: Int] = [:]
    func put(_ id: String, _ state: String) { try? "\(state)\n\(id)".write(to: dir.appendingPathComponent(id), atomically: true, encoding: .utf8); usleep(3000) }
    func read(_ dismissed: Date = .distantPast) -> [String] { SessionStatus.read(now: Date(), dismissed: dismissed, dir: dir, seats: &seats).crew.map { "\($0.name)\($0.seat)" } }
    put("a", "working"); put("b", "working"); check(read() == ["A0", "B1"], "in order of arrival")
    put("a", "waiting"); put("c", "working"); check(read() == ["A0", "B1", "C2"], "a state change keeps the seat")
    put("b", "done"); check(read(Date() + 1) == ["A0", "C2"], "a dismissed one leaves")
    put("d", "working"); put("b", "working"); check(read() == ["A0", "B1", "C2", "D3"], "and returns to its own seat")
    try? fm.removeItem(at: dir.appendingPathComponent("a")); _ = read(); put("e", "working"); check(read().first == "E0", "an ended session frees its seat")
    try? fm.removeItem(at: dir)

    check(Walker.allCases.allSatisfy { w in Crew.walker(0, chosen: w) == w && Set((0..<8).map { Crew.walker($0, chosen: w) }).count == 8 }, "your character first, then all the others")
    // 모든 폭과 인원에서 화면을 벗어나거나 서로 겹치지 않는다.
    var bad: [String] = [], unnamed: [String] = []
    let long = "ABCDEFGHIJKLMN"
    for width in [150, 160, 216, 240, 284, 426, 480, 493] { for n in 2...30 { for asking in [0, 1, n] {
        let all = (0..<n).map { Session(id: "\($0)", state: $0 < asking ? .waiting : .working, name: long, seat: $0) }
        for pace in [0.0, 13, 31, 47] {
            let p = Crew.places(all, width: width, pace: pace)
            let spans = p.map { (Int($0.target), Int($0.target) + 16 + ($0.tag.isEmpty ? 0 : 2 + Canvas.textWidth($0.tag) + ($0.session.state == .working ? 1 : 5))) }
            if spans.contains(where: { $0.0 < 0 || $0.1 > width - 5 }) || zip(spans, spans.dropFirst()).contains(where: { $0.1 >= $1.0 }) { bad.append("\(width)/\(n)/\(asking)") }
            if asking == 1, n <= 4, p.first(where: { $0.session.state == .waiting })?.tag.isEmpty != false { unnamed.append("\(width)/\(n)") }
            if asking == 1, !p.contains(where: { $0.session.state == .waiting }) { unnamed.append("\(width)/\(n)") }
        }
    } } }
    check(bad.isEmpty, "never off screen or overlapping \(Set(bad).sorted().prefix(5))")
    check(unnamed.isEmpty, "the one that waits is always there, with its name \(Set(unnamed).sorted().prefix(5))")

    var s = SceneState(); s.status = Demo.crew(.working); check(s.crew.isEmpty, "one session keeps the single mascot")
    s.status = Demo.crew(.working, .waiting, .done)
    check(s.crew.count == 3 && s.status.waitingNames == ["SERVER"] && s.status.doneNames == ["DOCS"] && !s.asleep, "two or more bring the crew")
    var actors: [String: Crew.Actor] = [:], jump = 0.0
    for i in 0..<400 {
        let p = Crew.places(i < 200 ? s.crew : Demo.crew(.done, .working, .working, .waiting).crew, width: 240, pace: Double(i))
        let next = Crew.step(actors, p, speed: 1)
        for (k, a) in next { jump = max(jump, abs(a.x - (actors[k]?.x ?? -16))) }
        actors = next
    }
    check(jump <= 4 && actors.count == 4 && actors.values.allSatisfy { $0.x >= 0 }, "they walk to their places, never jump")
    let app = App(); apps.append(app); app.window.alphaValue = 0; app.nextStats = .distantFuture; app.nextUsage = .distantFuture; app.window.orderFrontRegardless()
    func frame(_ s: SessionStatus) { app.state.status = s; app.nextStats = Date() + 3; app.nextUsage = Date() + 60; app.nextStatus = Date() + 1; app.frame() }
    app.state.walkerX = 150; frame(Demo.crew(.working)); let alone = app.state.walkerX
    frame(Demo.crew(.working, .working)); check(abs(app.state.actors["demo-0"]!.x - alone) <= 4, "the single mascot walks to its place")
    for _ in 0..<80 { frame(Demo.crew(.working, .working)) }
    let last = app.state.actors["demo-0"]!.x; frame(Demo.crew(.working)); check(app.state.actors.isEmpty && abs(app.state.walkerX - last) < 3, "and goes on from there when alone again")
    app.timer?.invalidate(); app.window.orderOut(nil)
    s.pace = 5; let one = Scene.walker(s); s.pace = 9; s.stride = 1; check(one != Scene.walker(s), "they move")
}

section("Sessions of other services")
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), fm = FileManager.default
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    for (f, t) in [("a", "working\nweb\nclaude"), ("b", "waiting\napi\ncodex"), ("c", "done\ndocs\nagy"), ("d", "working\nold"), ("e", "working\nx\nnonsense")] { try? t.write(to: dir.appendingPathComponent(f), atomically: true, encoding: .utf8); usleep(3000) }
    let crew = SessionStatus.read(dir: dir).crew
    check(crew.map(\.kind) == [.claude, .codex, .agy, .claude, .claude] && crew.map(\.name) == ["WEB", "API", "DOCS", "OLD", "X"], "service is read, older files count as Claude")
    try? fm.removeItem(at: dir)
    var s = SceneState(); s.status = SessionStatus([Session(id: "1", state: .working, name: "A", kind: .codex, seat: 0), Session(id: "2", state: .working, name: "B", kind: .agy, seat: 1)])
    let px = Set(Scene.walker(s).px); check(px.contains(0xFF00_0000 | Account.Kind.codex.tint) && px.contains(0xFF00_0000 | Account.Kind.agy.tint), "names use the service's color")
    check(Set(Hooks.kinds.map(\.sessionTint)).count == 3, "and the colors differ")
    func list(_ trust: String, _ command: String = "x/PixelDesk/hook.sh codex") -> [String: Any] { ["result": ["data": [["hooks": [["command": command, "trustStatus": trust]]]]]] }
    check(Hooks.needsReview(list("untrusted")) && Hooks.needsReview(list("modified")) && !Hooks.needsReview(list("trusted")) && !Hooks.needsReview(list("untrusted", "other")) && !Hooks.needsReview([:]), "Codex approval")
    let app = App(); apps.append(app); app.state.accounts = accounts(1, 1, 0); let codex = app.state.accounts.of(.codex)[0].id, claude = app.state.accounts.of(.claude)[0].id
    app.unchanged = [codex: 2, claude: 2]; try? fm.createDirectory(at: SessionStatus.dir, withIntermediateDirectories: true)
    let f = SessionStatus.dir.appendingPathComponent("t"); try? "working\nx\ncodex".write(to: f, atomically: true, encoding: .utf8); app.refreshStatus()
    check(app.unchanged == [codex: 0, claude: 2], "only the service at work is checked often again"); try? fm.removeItem(at: f)
}

section("Even pixels")
do {
    func fit(_ w: CGFloat, _ h: CGFloat, _ b: CGFloat) -> (Layout, CGRect) { PixelView.fit(CGSize(width: w, height: h), backing: b) }
    check(fit(960, 640, 2) == (Layout.normal, CGRect(x: 0, y: 0, width: 960, height: 640)), "1920x1280 looks as before")
    check(fit(480, 320, 2) == (Layout.normal, CGRect(x: 0, y: 0, width: 480, height: 320)), "the small window looks as before")
    check(fit(120, 80, 1).1.width == 120, "smaller than the picture still fits")
    let screens = [(1920, 480), (1920, 440), (1280, 400), (1480, 320), (2560, 720), (480, 1920), (400, 1280), (1080, 1920), (720, 1280), (1920, 1080), (2560, 1600), (3840, 2160), (1280, 800), (800, 480), (1024, 600), (1024, 768), (1280, 1024), (1080, 1080), (3440, 1440)]
    var empty: [String] = [], cut: [String] = []
    for (w, h) in screens {
        let (l, dot) = Layout.fit(Double(w), Double(h))
        if dot != dot.rounded() || Double(w) - Double(l.width) * dot >= dot || Double(h) - Double(l.height) * dot >= dot { empty.append("\(w)x\(h)") }
        // 계정이 많아도 모든 줄이 칸 안에 있고, 테두리 오른쪽과 아래로 넘치지 않는다.
        for (c, x, a) in [(2, 1, 1), (4, 2, 1), (0, 1, 0), (0, 0, 0)] {
            var s = SceneState(); s.layout = l; s.accounts = accounts(c, x, a); s.now = Date(timeIntervalSinceReferenceDate: 0)
            for a in s.accounts.all { let m = Limit(percent: 100, resetsAt: s.now + 600_000, updatedAt: s.now); s.usage.values[a.id] = AccountUsage(fiveHour: m, week: m, fable: a.kind == .claude ? Limit(percent: 100, resetsAt: s.now + 90_000, updatedAt: s.now) : nil) }
            let p = l.panel, room = p.h - 4, pages = Scene.pages(s.accounts.all, l)
            let px = Scene.base(s), border = px.px[(p.y + 1) * l.width + p.x]
            let right = (p.y + 1..<p.y + p.h - 1).allSatisfy { px.px[$0 * l.width + p.x + p.w - 1] == border && (p.x + p.w == l.width || px.px[$0 * l.width + p.x + p.w] == px.px[0]) }
            if px.width != l.width || px.rows.count != l.height || !right || p.y + p.h > l.height || pages.flatMap({ $0 }).flatMap(\.accounts).count != s.accounts.all.count
                || pages.contains(where: { $0.map(\.height).reduce(0, +) > room }) { cut.append("\(w)x\(h) \(c)/\(x)/\(a)") }
        }
    }
    check(empty.isEmpty, "every monitor shape is filled to the edge \(empty)")
    check(cut.isEmpty, "nothing is cut off on any monitor shape \(cut)")
    // 캐릭터 띠는 AI 칸과 상태 줄에 겹치지 않는다.
    check(screens.allSatisfy { w, h in let l = Layout.fit(Double(w), Double(h)).layout; return l.stage + Scene.stage.count <= l.height && (l.kind == .wide ? l.panel.y + l.panel.h < l.stage + 1 : l.stage + 17 < l.panel.y - 3) }, "the mascot has its own strip")
}

section("Demo mode")
do {
    let app = App(); apps.append(app); let l = accounts(2, 1, 1); app.state.accounts = l
    app.state.usage.orgs = [l.all[0].id: "Secret-One", l.all[2].id: "Secret-Two"]; app.state.accounts.aliases = [l.all[1].id: "SECRET"]
    app.state.usage.values[l.all[0].id] = AccountUsage(needsLogin: true)
    app.state.status = SessionStatus(waiting: 1, waitingNames: ["SECRET"])
    let before = app.state.accounts
    check(!app.demo && app.shown.accounts == before, "off at first")
    app.setDemo(true)
    var clean = true, seen: Set<String> = []
    for i in 0..<20 {
        app.state.now = Date(timeIntervalSinceReferenceDate: Double(i)); let s = app.shown
        if "\(s.usage) \(s.accounts) \(s.status)".uppercased().contains("SECRET") || s.usage.values.values.contains(where: \.needsLogin) { clean = false }
        seen.insert(s.celebrating ? "party" : s.status.waiting > 0 ? "ask" : s.status.done > 0 ? "done" : "walk")
    }
    check(clean, "no real name, account state or project is shown")
    check(seen.count == 4, "every animation takes a turn")
    check(app.shown.accounts.all.map(\.kind) == l.all.map(\.kind) && app.state.accounts == before, "same services, and the real state is untouched")
    check(app.view.menu?.items.contains { $0.action == #selector(App.endDemo) } == true, "the menu can turn it off")
    app.endDemo(); check(!app.demo && app.shown.accounts == before, "back to real")
}

section("Open at login")
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), plist = dir.appendingPathComponent("a/x.plist")
    AutoStart.install(URL(fileURLWithPath: "/Applications/PixelDesk.app"), to: plist)
    check(AutoStart.program(plist) == "/Applications/PixelDesk.app/Contents/MacOS/PixelDesk", "a downloaded app registers itself")
    check(AutoStart.canInstall(URL(fileURLWithPath: "/Applications/PixelDesk.app")) && !AutoStart.canInstall(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/PixelDesk.app"))
          && !AutoStart.canInstall(home.appendingPathComponent("Downloads/PixelDesk.app")), "only from an Applications folder")
    try? FileManager.default.removeItem(at: dir)
}

section("Characters")
do {
    var bad: [String] = [], still: [String] = [], drawn: Set<[UInt32]> = []
    for w in Walker.allCases {
        let frames = [w.frame(0), w.frame(1), w.calling(0), w.calling(1), w.frame(0, asleep: true)]
        if !frames.allSatisfy({ $0.count == 10 && $0.allSatisfy { r in r.count == 16 && r.allSatisfy { $0 == "." || w.colors[$0] != nil } } }) { bad.append(w.rawValue) }
        // 걷기, 부르기, 잠자기가 화면에서 서로 달라야 한다.
        func draw(_ step: Double, _ set: (inout SceneState) -> Void = { _ in }) -> [UInt32] {
            var s = SceneState(); s.walker = w; s.walkerX = 60; s.stride = step; s.mood = Mood(); s.status = SessionStatus(); set(&s)
            return Scene.walker(s).px
        }
        let call = { (s: inout SceneState) in s.status.waiting = 1 }, sleep = { (s: inout SceneState) in s.mood = Mood(.sleep) }
        if Set([draw(0), draw(1), draw(0, call), draw(1, call), draw(0, sleep)]).count != 5 { still.append(w.rawValue) }
        drawn.insert(draw(0))
    }
    check(bad.isEmpty, "every frame is 16x10 with known colors \(bad)")
    check(still.isEmpty, "every character moves, calls and sleeps \(still)")
    check(drawn.count == Walker.allCases.count && Walker.allCases.count == 8, "all characters look different")
}

section("Computer status")
do {
    check(StatItem.parse(["gpu", "", "gpu", "nope", "cpu"]) == [.gpu, nil, nil, nil] && StatItem.parse([]).count == 4, "saved choice is cleaned up")
    check(StatItem.choose(.up, at: 0, in: StatItem.standard) == [.up, .mem, .down, .cpu], "choosing a used item swaps the two")
    check(StatItem.choose(nil, at: 1, in: StatItem.standard) == [.cpu, nil, .down, .up], "a position can be empty")
    // 어떤 값이든 칸을 넘지 않아야 한다.
    let extremes = [SystemStats(), SystemStats(cpu: 1, mem: 1, down: 99.94e6, up: 2e9, gpu: 1, disk: 1, battery: 1, charging: true, read: 9.99e9, write: 999_400, swap: 99e9, uptime: 863_999, heat: 1),
                    SystemStats(down: 999_400, swap: 1, uptime: 86_400 * 999, heat: 9)]
    let wide = extremes.flatMap { s in StatItem.allCases.filter { i in
        let r = i.reading(s); return Canvas.textWidth(r.label) + Canvas.textWidth(r.value) + 3 > i.width || !(r.label + r.value).allSatisfy(Canvas.canDraw)
    } }
    check(wide.isEmpty, "every value fits its place \(wide)")
    let widest = StatItem.allCases.map(\.width).max()!; check(widest * 4 + 3 * 6 <= 222, "any four items fit")
    check(StatItem.battery.reading(SystemStats()).value == "--" && StatItem.battery.reading(SystemStats(battery: 0.1)).color == Palette.red, "no battery, low battery")
    let sampler = SystemSampler(); _ = sampler.sample([.read]); usleep(50_000)
    let s = sampler.sample([.mem, .disk, .uptime, .read, .battery, .swap, .heat])
    check((0.01...1).contains(s.mem) && (0.01...1).contains(s.disk ?? 0) && s.uptime > 1 && s.read >= 0, "reads real values")
    check(s.gpu == nil && s.down == 0, "unselected items are not measured")
}

section("Clock")
do {
    func draw(_ hour: Int, _ twelve: Bool, second: Int = 0) -> Canvas {
        var s = SceneState(); s.twelveHour = twelve; s.accounts = AccountList()
        s.now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 29, hour: hour, minute: 5, second: second))!
        return Scene.base(s)
    }
    check(draw(9, false) != draw(9, true) && draw(0, true) != draw(12, true), "12-hour clock tells midnight from noon")
    func colors(_ c: Canvas) -> Set<UInt32> { Set((5..<40).flatMap { y in c.px[(y * Canvas.width + 69)..<(y * Canvas.width + 94)] }) }
    check(colors(draw(9, false)).contains(0xFF00_0000 | Palette.text) && colors(draw(9, false, second: 1)) == [0xFF00_0000 | Palette.bg, 0xFF00_0000 | Palette.panel], "colon dims instead of disappearing")
    // AM/PM(163~186) 말고는 같은 숫자
    func digits(_ c: Canvas) -> [UInt32] { (0..<Canvas.height).flatMap { y in c.px[(y * Canvas.width)..<(y * Canvas.width + 160)] } }
    check(digits(draw(0, true)) == digits(draw(12, false)) && digits(draw(23, true)) == digits(draw(11, false)), "0 is 12, 23 is 11")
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
    try! "waiting\nmy_app".write(to: dir.appendingPathComponent("s0"), atomically: true, encoding: .utf8)
    check(SessionStatus.read(dir: dir).waitingNames == ["MY-APP"], "project name is read")
    try! fm.removeItem(at: dir.appendingPathComponent("s0"))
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
    app.queues[.claude]!.suspend() // 실제 조회는 하지 않고 요청만 본다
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
    app.queues[.claude]!.resume()
}

section("Drawing")
do {
    for k in Account.Kind.allCases { check(k.logo.rows.count == 9 && k.logo.rows.allSatisfy { $0.count == 9 && $0.allSatisfy { $0 == "." || k.logo.colors[$0] != nil } }, "\(k) logo") }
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

section("Settings")
do {
    let app = App(); apps.append(app)
    app.state.accounts = .parse(["claude/a", "codex/codex"], hidden: ["codex"]); app.state.accounts.save()
    app.queues[.claude]!.suspend(); app.queues[.codex]!.suspend()
    let codex = app.state.accounts.all[1], window = SettingsWindow(app) {}, m = window.model
    app.settings = window
    check(m.selected == "a" && app.contextMenu().items.count == 4, "first account is selected; the menu is short")
    app.show(codex, true); check(app.state.accounts.hidden.isEmpty && app.pending.map(\.id) == ["codex"], "showing an account checks it")
    app.show(codex, false); check(AccountList.load().hidden == ["codex"], "hiding is saved")
    check(app.status(codex).color == .gray, "hidden status")
    m.setName("work"); check(app.state.accounts.aliases == ["a": "WORK"] && !m.nameRefused, "name applies while typing")
    m.setName("한글"); check(m.nameRefused && app.state.accounts.aliases == ["a": "WORK"], "unusable name is refused")
    m.selected = "codex"; check(m.name == "" && !m.nameRefused, "each account has its own name")
    m.selected = "a"; check(m.name == "WORK", "saved name is shown")
    app.state.usage.values["a"] = AccountUsage(week: limit(5, 100, from: Date())); check(app.status(m.account!).color == .green, "connected")
    app.problems["a"] = "why"; app.state.usage.failures["a"] = 1; check(app.status(m.account!).color == .yellow, "one failure is only a warning")
    app.state.accounts.remove(m.account!); app.changed(); check(m.selected == "codex", "selection moves on after removing")
    app.setTwelveHour(true); app.setItem(.gpu, at: 1)
    check(SceneState().twelveHour && SceneState().items == [.cpu, .gpu, .down, .up], "clock and status choices are saved")
    app.setWalker(.cat); check(Walker.selected == .cat, "character")
    m.cliPath = "/x"; check(CLI.dirs().first == "/x", "CLI folder"); m.cliPath = ""; check(defaults.string(forKey: "cliPath") == nil, "CLI folder cleared")
    defaults.set("Not There", forKey: "screen"); check(Placement.names.last == "Not There" && !Placement.connected("Not There"), "unplugged monitor stays in the list")
    check(AutoStart.parse("\t\"x\" => disabled\n\t\"local.pixeldesk\" => enabled") && !AutoStart.parse("\t\"local.pixeldesk\" => disabled"), "open at login")
    app.settings = nil; app.queues[.claude]!.resume(); app.queues[.codex]!.resume()
    weak var gone: SettingsWindow?
    autoreleasepool { let w = SettingsWindow(app) {}; gone = w }
    check(gone == nil, "closing frees the window")
}

section("Other services")
do {
    let n = Date(timeIntervalSince1970: 1_798_700_000) // 2026-12-31
    func j(_ s: String) -> [String: Any] { try! Services.object(Data(s.utf8)) }
    func reason(_ f: () throws -> AccountUsage?) -> Failure? { do { _ = try f(); return nil } catch { return error as? Failure } }

    let co = try? CopilotReader.parse(j(#"{"result":{"quotaSnapshots":{"chat":{"isUnlimitedEntitlement":true,"entitlementRequests":-1,"remainingPercentage":100},"premium_interactions":{"isUnlimitedEntitlement":false,"entitlementRequests":300,"usedRequests":75,"remainingPercentage":75,"resetDate":"2027-01-01T00:00:00Z"}}}}"#), now: n)
    check(co?.week?.percent == 25 && co?.week?.window == "MONTH" && co?.week?.resetsAt != nil, "Copilot premium requests")
    check((try? CopilotReader.parse(j(#"{"error":{"message":"Request failed: Not authenticated. Please authenticate first."}}"#)))?.needsLogin == true, "Copilot logged out")
    check(reason { try CopilotReader.parse(j(#"{"result":{"quotaSnapshots":{"chat":{"isUnlimitedEntitlement":true,"remainingPercentage":100}}}}"#)) } == .noLimit, "Copilot without a limit")

    let grok = try? GrokReader.parse(j(#"{"result":{"config":{"monthlyLimit":{"val":2000},"used":{"val":500},"billingPeriodStart":"2026-12-01T00:00:00Z","billingPeriodEnd":"2027-01-01T00:00:00Z"}}}"#), now: n)
    check(grok?.week?.percent == 25 && grok?.week?.window == "MONTH", "Grok monthly credits")
    let weekly = try? GrokReader.parse(j(#"{"result":{"config":{"creditUsagePercent":12.5,"currentPeriod":{"start":"2026-12-25T00:00:00Z","end":"2027-01-01T00:00:00Z"}}}}"#), now: n)
    check(weekly?.week?.percent == 12.5 && weekly?.week?.window == "WEEK", "Grok weekly percentage")
    check((try? GrokReader.parse(j(#"{"error":{"code":-32000,"message":"Authentication required"}}"#)))??.needsLogin == true, "Grok logged out")
    check((try? GrokReader.parse(usage: j(#"{"status":"ok","period":"weekly","usedPercent":68.31,"resetsAt":"2027-01-03T01:56:22Z","partialFailure":null}"#)))??.week?.percent == 68.31, "Grok usage command")

    let q = try? QwenReader.parse(j(#"{"individual":{"status":"active","tiers":[{"tier":"pro","windowType":"weekly","usedPct":40,"remainingPct":60,"resetAt":"2027-01-03T00:00:00.000Z"},{"tier":"pro","windowType":"monthly","usedPct":10,"remainingPct":90,"resetAt":null}]},"team":{"status":"not_subscribed"}}"#), now: n)
    check(q?.week?.percent == 40 && q?.week?.window == "WEEK" && q?.week?.resetsAt != nil, "Qwen shows the limit used most")
    check(reason { try QwenReader.parse(j(#"{"individual":{"status":"not_subscribed"}}"#)) } == .noLimit, "Qwen without a plan")

    let mm = try? MiniMaxReader.parse(j(#"{"model_remains":[{"model_name":"general","current_interval_remaining_percent":92,"current_interval_status":1,"end_time":1798710000000,"current_weekly_remaining_percent":55,"current_weekly_status":1,"weekly_end_time":1799000000000},{"model_name":"video","current_interval_remaining_percent":0,"current_interval_status":3,"current_weekly_remaining_percent":0,"current_weekly_status":3}]}"#), now: n)
    check(mm?.fiveHour?.percent == 8 && mm?.week?.percent == 45 && mm?.main?.key == "week", "MiniMax; models outside the plan are ignored")

    let muse = try? MuseReader.read(Data(#"{"schemaVersion":1,"allowance":{"tier":"x","window":{"usedPercent":17.25,"resetsAtMs":1798710000000},"weekly":{"usedPercent":9,"resetsAtMs":0}},"reason":null}"#.utf8))
    check(muse?.fiveHour?.percent == 17.25 && muse?.week?.resetsAt == nil && muse?.main?.key == "5h", "Muse")
    check((try? MuseReader.read(Data("muse usage: not logged in: run `muse login` first".utf8)))?.needsLogin == true, "Muse logged out")

    let bal = try? DeepSeekReader.parse(j(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"0.00"},{"currency":"USD","total_balance":"12.34"}]}"#), now: n)
    check(bal?.week?.amount == "$12.34" && DeepSeekReader.money(12345.6) == "12346", "DeepSeek balance")
    var w = LimitWatcher(); check(w.update("d.week", Limit(percent: 99, resetsAt: nil, updatedAt: n, amount: "$1")) == nil, "an amount never triggers a limit warning")

    let std = CursorReader.parse("Usage • Pro Resets Jan 1\nIncluded   12.5% used\n  Auto   3% used", now: n)
    check(std?.week?.percent == 12.5 && std?.week?.resetsAt == Date(timeIntervalSince1970: 1_798_761_600), "Cursor plan; the year turns over")
    check(CursorReader.parse("Usage • Enterprise Resets Jan 1\nCurrent cycle     $1,234.50\nPrevious period   $9", now: n)?.week?.amount == "$1234", "Cursor company plan shows what was spent")
    check(CursorReader.parse("Loading usage data...", now: n) == nil && CursorReader.plain(Data("\u{1B}[2K\u{1B}[1mHi\u{1B}[0m\u{1B}]0;t\u{07}!".utf8)) == "Hi!", "Cursor screen text")

    var buf = Data("Content-Length: 2\r\n\r\n{}Content-Length: 5\r\n\r\n{\"".utf8)
    check(RPC.next(&buf, true) == Data("{}".utf8) && RPC.next(&buf, true) == nil && buf.count > 20, "messages arriving in pieces")

    // 실행까지: 가짜 CLI로 물음과 답을 주고받는다.
    tool(".local/bin/copilot", """
    n=0; while IFS= read -r l; do case "$l" in *'"id":'*) ;; esac; n=$((n+1)); [ $n = 1 ] && r() { b="$1"; printf 'Content-Length: %d\\r\\n\\r\\n%s' ${#b} "$b"; } && r '{"method":"x","id":1}' && r '{"id":1,"result":{}}' && r '{"id":2,"error":{"message":"Not authenticated"}}'; done
    """)
    check((try? Account(kind: .copilot, id: "copilot").usage())?.needsLogin == true, "Copilot conversation")
    tool(".local/bin/grok", "exit 0")
    check(reason { try Account(kind: .grok, id: "grok").usage() } != nil, "a CLI that quits at once is only an error")

    tool(".local/bin/cursor-agent", #"""
    [ "$1" = status ] && { echo '{"isAuthenticated":true,"userInfo":{"teamName":"Acme"}}'; exit; }
    [ -t 0 ] || exit 1
    stty -echo -icanon; echo "Workspace Trust Required"; echo "[a] Trust this workspace"
    k=$(dd bs=1 count=1 2>/dev/null); [ "$k" = a ] || exit 1
    echo "Cursor Agent"; t=$(dd bs=1 count=6 2>/dev/null); [ "$t" = /usage ] || exit 1
    [ -e "$HOME/no-menu" ] || echo "/usage Show plan and on-demand usage"
    dd bs=1 count=1 2>/dev/null >/dev/null; touch "$HOME/entered"; echo "Usage Pro Resets Jan 1"; echo "Included 34% used"; sleep 20
    """#)
    let cu = Account(kind: .cursor, id: "cursor"), entered = home.appendingPathComponent("entered").path
    let got = try? cu.usage(); check(got?.week?.percent == 34 && got?.org == "Acme", "Cursor screen is opened and read")
    try? fm.removeItem(atPath: entered); fm.createFile(atPath: home.appendingPathComponent("no-menu").path, contents: nil)
    check(reason { try cu.usage() } != nil && !fm.fileExists(atPath: entered), "Enter is never pressed without the menu")
}

section("API key")
do {
    func wait(_ done: () -> Bool) { let end = Date() + 8; while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.05) } }
    let store = home.appendingPathComponent("keychain").path
    tool("fake/security", """
    case "$1" in -i) read -r l; echo "${l##* }" > "\(store)";; find-generic-password) cat "\(store)";; delete-generic-password) rm "\(store)";; esac
    """)
    tool("fake/curl", """
    echo "$*" >> "\(home.path)/curl-args"; case "$(cat)" in *good-key-1*) echo '{"balance_infos":[{"currency":"USD","total_balance":"5.00"}]}'; printf 200;; *) echo '{}'; printf 401;; esac
    """)
    Secret.tool = home.appendingPathComponent("fake/security"); DeepSeekReader.curl = home.appendingPathComponent("fake/curl")
    let app = App(); app.state.accounts = AccountList()
    let a = app.connect(.deepseek, key: " good-key-1\n")
    wait { app.state.usage.values[a.id] != nil }
    check(app.state.usage.values[a.id]?.week?.amount == "$5.00" && AccountList.load().all == [a], "a working key is saved")
    check((try? String(contentsOfFile: home.path + "/curl-args", encoding: .utf8))?.contains("good-key") == false, "the key never appears on the command line")
    check(!DeepSeekReader.plausible("x\"\nurl=evil") && Secret.save("a b", "x") == false, "odd keys are refused")
    app.removeNow(a); wait { !fm.fileExists(atPath: store) }
    check(!fm.fileExists(atPath: store), "removing deletes the key")
}

section("Login in a Terminal window")
do {
    func wait(_ done: () -> Bool) { let end = Date() + 8; while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.05) } }
    tool("fake/open", "exec /bin/bash \"$3\" >/dev/null 2>&1"); Terminal.opener = home.appendingPathComponent("fake/open").path
    tool(".local/bin/mmx", """
    f="${MMX_CONFIG_DIR:-$HOME}/mmx-on"
    case "$*" in "auth login"*) touch "$f";; "auth status"*) [ -f "$f" ] || exit 3;; "auth logout") rm "$f";; *) echo '{"model_remains":[{"current_interval_remaining_percent":90}]}';; esac
    """)
    let app = App(); app.state.accounts = AccountList()
    let a = app.add(.minimax, shared: false)!
    wait { app.state.usage.values[a.id] != nil }
    check(app.state.usage.values[a.id]?.fiveHour?.percent == 10 && fm.fileExists(atPath: a.dir.path + "/mmx-on") && !fm.fileExists(atPath: home.path + "/mmx-on"), "separate login in its own folder")
    check(((try? fm.contentsOfDirectory(atPath: supportDir.path + "/login")) ?? []).isEmpty, "the script is cleaned up")
    app.removeNow(a)
}

section("Continuing a conversation")
do {
    let id = "11111111-2222-4333-8444-555555555555", dir = claudeHome.appendingPathComponent("projects/-w-my-app"), f = dir.appendingPathComponent(id + ".jsonl")
    let folder = home.appendingPathComponent("my 'app").path
    try! fm.createDirectory(at: dir, withIntermediateDirectories: true); try! fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let cwd = String(decoding: try! JSONSerialization.data(withJSONObject: folder, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    let body = """
    {"type":"user","sessionId":"\(id)","cwd":\(cwd),"text":"\\"aiTitle\\":\\"fake\\""}
    {"type":"ai-title","aiTitle":"Fix \\"login\\"","sessionId":"\(id)"}
    {"type":"assistant","message":{"usage":{"input_tokens":3,"cache_creation_input_tokens":1000,"cache_read_input_tokens":41000,"output_tokens":9}}}

    """
    try! body.write(to: f, atomically: true, encoding: .utf8)
    let own = Account(kind: .claude, id: "claude-7"), term = Account(kind: .claude, id: "claude"), codex = Account(kind: .codex, id: "codex")
    let list = AccountList(all: [term, own, codex, Account(kind: .agy, id: "agy")])
    let all = Conversation.recent(list.all); let c = all[0]
    check(all.count == 1 && c.folder == folder && c.title == "Fix \"login\"" && c.tokens == 42003, "reads folder, title and length")
    check(Conversation.recent(list.all, now: Date() + 4 * 86400).isEmpty, "old ones are left out")
    check(Handoff.targets(c, list) == [own, codex], "offers other Claude accounts and Codex")

    let ran = home.appendingPathComponent("ran").path
    func text(_ p: String) -> String { (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }
    func wait(_ done: () -> Bool) { let end = Date() + 8; while !done(), Date() < end { RunLoop.main.run(until: Date() + 0.05) } }
    tool("fake/open", "exec /bin/bash \"$3\" >/dev/null 2>&1"); Terminal.opener = home.appendingPathComponent("fake/open").path
    try? "{}".write(to: claudeHome.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    tool(".local/bin/claude", "{ pwd; echo \"$CLAUDE_CONFIG_DIR|$ANTHROPIC_API_KEY\"; echo \"$*\"; } > '\(ran)'")
    setenv("ANTHROPIC_API_KEY", "x", 1)
    let app = App(); apps.append(app); app.handOff(c, to: own); wait { text(ran).split(separator: "\n").count == 3 }
    unsetenv("ANTHROPIC_API_KEY")
    check(text(ran).replacingOccurrences(of: "/private/var/", with: "/var/").split(separator: "\n").map(String.init) == [folder, own.dir.path + "|", "--resume \(f.path.replacingOccurrences(of: "/private/var/", with: "/var/")) --fork-session --settings \(claudeHome.path)/settings.json"], "Claude opens a copy with the chosen account")

    // 가짜 Codex: 넘겨받은 사본을 확인하고 새 대화 번호를 준다.
    tool(".local/bin/codex", """
    if [ "$1" = resume ]; then echo "$2" > '\(ran)'; exit; fi
    read -r l; echo '{"id":1,"result":{}}'; read -r l; read -r l
    p=$(echo "$l" | sed 's/.*"path":"\\([^"]*\\)".*/\\1/'); cp "$p" '\(ran).copy'; echo "$p" > '\(ran).path'
    echo '{"id":2,"result":{"importId":"i"}}'
    echo '{"method":"externalAgentConfig/import/completed","params":{"itemTypeResults":[{"itemType":"SESSIONS","successes":[{"target":"01a2-b"}],"failures":[]}]}}'; sleep 5
    """)
    app.handOff(c, to: codex); wait { text(ran) == "01a2-b\n" }
    let copied = text(ran + ".path").trimmingCharacters(in: .whitespacesAndNewlines), newID = URL(fileURLWithPath: copied).deletingPathExtension().lastPathComponent
    check(text(ran) == "01a2-b\n" && newID != id && text(ran + ".copy") == body.replacingOccurrences(of: id, with: newID), "Codex gets a renumbered copy and opens it")
    check((try? fm.contentsOfDirectory(atPath: dir.path)) == [id + ".jsonl"] && text(f.path) == body, "the copy is removed and the original is untouched")
    tool(".local/bin/codex", "read -r l; echo '{\"id\":1,\"result\":{}}'; read -r l; read -r l; echo '{\"id\":2,\"error\":{\"code\":-32601}}'; sleep 5")
    check({ do { _ = try Handoff.importToCodex(c, codex, codex.cli!); return false } catch { return error as? Failure == .format } }(), "an old Codex gives a clear error")
    app.setHandoff(true); check(app.contextMenu().items.count == 5, "in the menu only when turned on"); app.setHandoff(false)
    let menu = NSMenu(); app.state.accounts = list; app.menuNeedsUpdate(menu)
    check(menu.items.count == 1 && menu.items[0].submenu?.items.count == 2, "menu lists the conversation and accounts")
    try? fm.removeItem(at: dir)
}

section("How often to check")
do {
    let app = App(), n = Date(); app.queues.values.forEach { $0.suspend() }
    app.state.accounts = .parse(["claude/a", "cursor/cursor"], hidden: [])
    app.refreshDue(n); check(app.pending.count == 2, "everything at first")
    app.pending = []; app.state.usage.values = ["a": AccountUsage(), "cursor": AccountUsage()]
    app.refreshDue(n + 180); check(app.pending.map(\.id) == ["a"], "monthly services less often")
    app.pending = []; app.state.usage.failures["cursor"] = 1; app.refreshDue(n + 200); check(app.pending.map(\.id).contains("cursor"), "a failure is retried soon")
    let a = app.state.accounts.all[0], c = app.state.accounts.all[1]
    app.pending = []; app.state.usage.failures = ["a": 1]; app.checked["a"] = n; app.refreshDue(n + 60); check(app.pending.isEmpty, "but not every minute")
    app.state.usage.failures = [:]
    app.unchanged = ["a": 1]; check(app.interval(a) == 360, "slower when nothing changed")
    app.unchanged = ["a": 50, "cursor": 50]; check(app.interval(a) == 540 && app.interval(c) == 1800, "but only up to three times")
    check(Account.Kind.allCases.allSatisfy { k in app.unchanged["x"] = 9; return app.interval(Account(kind: k, id: "x")) < k.interval * 5 }, "always checked before the value dims")
    app.queues.values.forEach { $0.resume() }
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
