import Darwin
import Foundation

// Cursor, Copilot, Grok, DeepSeek, Qwen, MiniMax, Muse. 모두 토큰을 소비하지 않는다.

/// 이 서비스들의 로그인 확인과 사용량 조회. 형식을 읽는 parse는 따로 두어 예시 응답으로 시험한다.
enum Services {
    static func login(_ a: Account, _ tool: URL) throws -> Account.Login {
        switch a.kind {
        case .cursor: return try CursorReader.status(a, tool)
        case .copilot:
            let r = try CopilotReader.ask(a, tool, ["auth.getStatus"])[0]["result"] as? [String: Any]
            guard let on = r?["isAuthenticated"] as? Bool else { throw Failure.format }
            return Account.Login(signedIn: on)
        case .qwen, .minimax:
            // Qwen은 2, MiniMax는 3으로 끝나면 로그아웃 상태다.
            let args = a.kind == .qwen ? ["auth", "status", "--format", "json"] : ["auth", "status", "--output", "json", "--non-interactive"]
            guard let code = exitCode(tool, args, env: a.env(tool), timeout: 20) else { throw Failure.timeout }
            if code == (a.kind == .qwen ? 2 : 3) { return Account.Login(signedIn: false) }
            guard code == 0 else { throw Failure.exit(code) }
            return Account.Login(signedIn: true)
        case .deepseek: return Account.Login(signedIn: try !usage(a, tool).needsLogin, identity: Secret.read(a.id) ?? "")
        default: return Account.Login(signedIn: try !usage(a, tool).needsLogin)
        }
    }

    static func usage(_ a: Account, _ tool: URL) throws -> AccountUsage {
        func json(_ args: [String], timeout: TimeInterval = 30) throws -> [String: Any] {
            try object(runTool(tool, args, env: a.env(tool), cwd: a.workDir, timeout: timeout))
        }
        switch a.kind {
        case .cursor: return try CursorReader.read(a, tool)
        case .copilot: return try CopilotReader.parse(CopilotReader.ask(a, tool, ["account.getQuota"])[0])
        case .grok: return try GrokReader.read(a, tool)
        case .qwen: return try QwenReader.parse(json(["subscription", "tokenplan", "status", "--format", "json"]))
        case .minimax: return try MiniMaxReader.parse(json(["quota", "show", "--output", "json", "--non-interactive"]))
        case .muse: return try MuseReader.read(runTool(tool, ["usage", "--json"], env: a.env(tool), cwd: a.workDir, timeout: 30, anyStatus: true, errors: true))
        case .deepseek:
            guard let key = Secret.read(a.id) else { return AccountUsage(needsLogin: true, org: "") }
            return try DeepSeekReader.balance(key) ?? AccountUsage(needsLogin: true, org: "")
        case .claude, .codex, .agy: throw Failure.format
        }
    }

    static func object(_ d: Data) throws -> [String: Any] {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Failure.format }
        return j
    }

    /// 소수점 초가 있거나, 날짜만 오는 경우도 읽는다.
    static func date(_ v: Any?) -> Date? {
        if let ms = v as? Double { return ms > 0 ? Date(timeIntervalSince1970: ms / 1000) : nil }
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        for o: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds], [.withFullDate]] {
            f.formatOptions = o
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// 기간의 길이로 이름을 정한다.
    static func window(from: Date?, to: Date?) -> String {
        guard let from, let to else { return "" }
        let days = Int((to.timeIntervalSince(from) / 86400).rounded())
        return days >= 28 ? "MONTH" : days == 7 ? "WEEK" : days > 0 ? "\(days)D" : ""
    }
}

enum CopilotReader {
    /// 공식 SDK가 쓰는 방법 그대로 CLI에 물어본다.
    static func ask(_ a: Account, _ tool: URL, _ methods: [String]) throws -> [[String: Any]] {
        try RPC.ask(a, tool, ["--headless", "--no-auto-update", "--stdio"], first: ("connect", [:]), methods, framed: true)
    }

    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage {
        if let e = (j["error"] as? [String: Any])?["message"] as? String {
            guard e.localizedCaseInsensitiveContains("not authenticated") else { throw Failure.format }
            return AccountUsage(needsLogin: true, org: "")
        }
        guard let all = (j["result"] as? [String: Any])?["quotaSnapshots"] as? [String: [String: Any]] else { throw Failure.format }
        let limited = all.filter { $0.value["isUnlimitedEntitlement"] as? Bool != true && $0.value["entitlementRequests"] as? Double != -1 }
            .compactMapValues { q in (q["remainingPercentage"] as? Double).map { Limit(percent: min(100, max(0, 100 - $0)), resetsAt: Services.date(q["resetDate"]), updatedAt: now, window: "MONTH") } }
        // 유료 모델 요청 한도를 보여주고, 없으면 가장 많이 쓴 것을 고른다.
        guard let l = limited["premium_interactions"] ?? limited.values.max(by: { $0.percent < $1.percent }) else { throw Failure.noLimit }
        return AccountUsage(week: l)
    }
}

enum GrokReader {
    static func read(_ a: Account, _ tool: URL) throws -> AccountUsage {
        let j = try RPC.ask(a, tool, ["agent", "stdio"], first: ("initialize", ["protocolVersion": 1, "clientCapabilities": [String: Any]()]), ["_x.ai/billing"])[0]
        if let u = try parse(j) { return u }
        // 이 물음에 답하지 않는 버전은 usage 명령이 있다.
        guard let d = try? runTool(tool, ["usage", "--json"], env: a.env(tool), cwd: a.workDir, timeout: 30), let u = try parse(usage: Services.object(d)) else { throw Failure.noLimit }
        return u
    }

    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage? {
        if let e = j["error"] as? [String: Any] {
            guard (e["message"] as? String)?.localizedCaseInsensitiveContains("authentication required") == true else { return nil }
            return AccountUsage(needsLogin: true, org: "")
        }
        guard let r = j["result"] as? [String: Any] else { return nil }
        let c = r["config"] as? [String: Any] ?? r, cycle = c["billingCycle"] as? [String: Any] ?? [:], period = c["currentPeriod"] as? [String: Any] ?? [:]
        func amount(_ v: Any?) -> Double? { (v as? [String: Any])?["val"] as? Double }
        let spent = c["usage"] as? [String: Any]
        let used = amount(c["used"]) ?? amount(spent?["includedUsed"]) ?? amount(spent?["totalUsed"])
        let share = used.flatMap { u in amount(c["monthlyLimit"]).flatMap { $0 > 0 ? u / $0 * 100 : nil } }
        guard let p = c["creditUsagePercent"] as? Double ?? share else { return nil }
        let from = Services.date(period["start"] ?? c["billingPeriodStart"] ?? cycle["billingPeriodStart"])
        let to = Services.date(period["end"] ?? c["billingPeriodEnd"] ?? cycle["billingPeriodEnd"])
        return AccountUsage(week: Limit(percent: min(100, max(0, p)), resetsAt: to, updatedAt: now, window: Services.window(from: from, to: to)))
    }

    static func parse(usage j: [String: Any], now: Date = Date()) throws -> AccountUsage? {
        guard j["status"] as? String == "ok", j["partialFailure"] is NSNull || j["partialFailure"] == nil, let p = j["usedPercent"] as? Double else { return nil }
        let period = j["period"] as? String
        return AccountUsage(week: Limit(percent: p, resetsAt: Services.date(j["resetsAt"]), updatedAt: now,
                                        window: period == "weekly" ? "WEEK" : period == "monthly" ? "MONTH" : ""))
    }
}

enum QwenReader {
    /// 개인 요금제의 기간별 한도와 팀 좌석의 월 한도 중 가장 많이 쓴 것
    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage {
        func list(_ edition: String, _ key: String) -> [[String: Any]] { (j[edition] as? [String: Any])?[key] as? [[String: Any]] ?? [] }
        guard j["individual"] != nil || j["team"] != nil else { throw Failure.format }
        let all = (list("individual", "tiers") + list("team", "seatSummaries")).compactMap { t -> Limit? in
            guard let left = t["remainingPct"] as? Double else { return nil }
            let w = t["windowType"] as? String ?? "monthly"
            return Limit(percent: 100 - left, resetsAt: Services.date(t["resetAt"]), updatedAt: now, window: w == "weekly" ? "WEEK" : w == "five_hour" ? "5H" : "MONTH")
        }
        guard let most = all.max(by: { $0.percent < $1.percent }) else { throw Failure.noLimit }
        return AccountUsage(week: most)
    }
}

enum MiniMaxReader {
    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage {
        guard let models = j["model_remains"] as? [[String: Any]] else { throw Failure.noLimit } // 종량제 키는 잔액만 온다
        /// 상태 3은 요금제에 없거나 제한이 없는 모델
        func most(_ prefix: String, _ end: String) -> Limit? {
            models.filter { $0["\(prefix)_status"] as? Int != 3 }.compactMap { m in
                (m["\(prefix)_remaining_percent"] as? Double).map { Limit(percent: min(100, max(0, 100 - $0)), resetsAt: Services.date(m[end]), updatedAt: now) }
            }.max { $0.percent < $1.percent }
        }
        let u = AccountUsage(fiveHour: most("current_interval", "end_time"), week: most("current_weekly", "weekly_end_time"))
        if u.limits.isEmpty { throw Failure.noLimit }
        return u
    }
}

enum MuseReader {
    /// 로그아웃 상태면 JSON 없이 오류 문구만 나온다.
    static func read(_ d: Data) throws -> AccountUsage {
        let text = String(decoding: d, as: UTF8.self)
        if text.contains("not logged in") { return AccountUsage(needsLogin: true, org: "") }
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { throw Failure.format }
        return try parse(Services.object(Data(text[a...b].utf8)))
    }

    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage {
        guard let a = j["allowance"] as? [String: Any] else {
            throw j["reason"] is String ? Failure.noLimit : .format
        }
        func limit(_ k: String) -> Limit? {
            guard let w = a[k] as? [String: Any], let p = w["usedPercent"] as? Double else { return nil }
            return Limit(percent: p, resetsAt: Services.date(w["resetsAtMs"]), updatedAt: now)
        }
        let u = AccountUsage(fiveHour: limit("window"), week: limit("weekly"))
        if u.limits.isEmpty { throw Failure.noLimit }
        return u
    }
}

/// CLI가 없어 문서에 공개된 잔액 API를 쓴다. 키는 사용자가 설정에서 넣고, api.deepseek.com에만 보낸다.
enum DeepSeekReader {
    static var curl = URL(fileURLWithPath: "/usr/bin/curl")

    static func plausible(_ key: String) -> Bool { key.wholeMatch(of: /[A-Za-z0-9_\-]{8,200}/) != nil }

    /// 키가 틀리면 nil. 키는 명령줄에 드러나지 않게 표준 입력으로 넘긴다.
    static func balance(_ key: String) throws -> AccountUsage? {
        guard plausible(key) else { return nil }
        let d = try runTool(curl, ["-q", "-sS", "--max-time", "20", "--proto", "=https", "-w", "\n%{http_code}", "-K", "-", "https://api.deepseek.com/user/balance"],
                            timeout: 25, input: Data("header = \"Authorization: Bearer \(key)\"\n".utf8))
        let text = String(decoding: d, as: UTF8.self), cut = text.lastIndex(of: "\n") ?? text.startIndex
        switch text[cut...].trimmingCharacters(in: .whitespacesAndNewlines) {
        case "200": return try parse(Services.object(Data(text[..<cut].utf8)))
        case "401": return nil
        default: throw Failure.format
        }
    }

    static func parse(_ j: [String: Any], now: Date = Date()) throws -> AccountUsage {
        let all = (j["balance_infos"] as? [[String: Any]] ?? []).compactMap { b in
            (b["total_balance"] as? String).flatMap(Double.init).map { (value: $0, sign: b["currency"] as? String == "CNY" ? "¥" : "$") }
        }
        guard let b = all.first(where: { $0.value > 0 }) ?? all.first else { throw Failure.format }
        return AccountUsage(week: Limit(percent: 0, resetsAt: nil, updatedAt: now, amount: b.sign + money(b.value)), org: "")
    }

    /// 좁은 칸에 들어가도록 천 이상은 소수점을 뺀다.
    static func money(_ v: Double) -> String { String(format: v >= 1000 ? "%.0f" : "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
}

/// macOS 키체인. 앱을 새로 빌드할 때마다 접근 허용을 묻지 않도록 시스템의 security 명령을 쓴다.
enum Secret {
    static var tool = URL(fileURLWithPath: "/usr/bin/security")

    static func save(_ key: String, _ id: String) -> Bool {
        guard DeepSeekReader.plausible(key) else { return false }
        _ = try? runTool(tool, ["-i"], timeout: 20, input: Data("add-generic-password -U -s PixelDesk -a \(id) -w \(key)\n".utf8))
        return read(id) == key
    }
    static func read(_ id: String) -> String? {
        let d = try? runTool(tool, ["find-generic-password", "-s", "PixelDesk", "-a", id, "-w"], timeout: 20)
        return d.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    static func remove(_ id: String) { _ = try? runTool(tool, ["delete-generic-password", "-s", "PixelDesk", "-a", id], timeout: 20) }
}

/// Cursor는 사용량을 대화 화면의 /usage로만 보여준다. 가상 터미널에서 그 화면만 열어 읽고 닫는다.
enum CursorReader {
    static func status(_ a: Account, _ tool: URL) throws -> Account.Login {
        let j = try Services.object(runTool(tool, ["status", "--format", "json"], env: a.env(tool), cwd: a.workDir, timeout: 30, anyStatus: true))
        guard let on = j["isAuthenticated"] as? Bool else { throw Failure.format }
        let u = j["userInfo"] as? [String: Any]
        return Account.Login(signedIn: on, org: on ? u?["teamName"] as? String ?? "" : "")
    }

    static func read(_ a: Account, _ tool: URL) throws -> AccountUsage {
        let s = try status(a, tool)
        guard s.signedIn else { return AccountUsage(needsLogin: true, org: "") }
        var u = try screen(a, tool)
        u.org = s.org
        return u
    }

    static func parse(_ text: String, now: Date = Date()) -> AccountUsage? {
        guard let reset = text.matches(of: /Resets ([A-Z][a-z]{2} \d{1,2})|Current period/).last else { return nil }
        let at = reset.1.flatMap { day(String($0), now: now) }
        if let p = text.matches(of: /Included:? +<?(\d+(?:\.\d+)?)% used/).last.flatMap({ Double($0.1) }) {
            return AccountUsage(week: Limit(percent: p, resetsAt: at, updatedAt: now, window: "MONTH"))
        }
        // 회사 요금제는 한도 없이 이번 달에 쓴 금액만 나온다.
        guard let m = text.matches(of: /Current(?: cycle|:) +\$([\d,]+(?:\.\d+)?)/).last,
              let v = Double(m.1.replacingOccurrences(of: ",", with: "")) else { return nil }
        return AccountUsage(week: Limit(percent: 0, resetsAt: at, updatedAt: now, window: "MONTH", amount: "$" + DeepSeekReader.money(v)))
    }

    /// "Jan 1"처럼 날짜만 나오고 기준은 UTC다.
    static func day(_ s: String, now: Date) -> Date? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.calendar = cal; f.dateFormat = "MMM d yyyy"
        let y = cal.component(.year, from: now)
        return [y, y + 1].lazy.compactMap { f.date(from: "\(s) \($0)") }.first { $0 > now.addingTimeInterval(-86400) }
    }

    /// 색과 커서 이동을 빼고 글자만 남긴다.
    static func plain(_ d: Data) -> String {
        String(decoding: d, as: UTF8.self).replacing(/\u{1B}\[[0-9;?<>=]*[A-Za-z]|\u{1B}\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)|\u{1B}[()][B0]|\u{1B}[=>78]/, with: "")
    }

    /// 메뉴에서 /usage를 확인했을 때만 Enter를 누르므로, 화면이 바뀌어도 AI에게 말을 걸지 않는다.
    private static func screen(_ a: Account, _ tool: URL) throws -> AccountUsage {
        // 사용자의 Cursor 설정과 대화 기록에 섞이지 않게 앱 폴더를 쓴다. 로그인은 Cursor가 키체인에서 찾는다.
        let own = supportDir.appendingPathComponent("cursor")
        try? FileManager.default.removeItem(at: own.appendingPathComponent("config/chats"))
        var env = a.env(tool)
        env.merge(["CURSOR_CONFIG_DIR": own.path + "/config", "CURSOR_DATA_DIR": own.path + "/data", "TERM": "xterm-256color",
                   "NO_COLOR": "1", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]) { $1 }
        var master: Int32 = -1, slave: Int32 = -1, size = winsize(ws_row: 50, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { throw Failure.notRunnable }
        defer { close(master) }
        // 다른 조회가 만드는 자식이 이 터미널을 붙잡지 않게 한다.
        _ = fcntl(master, F_SETFD, FD_CLOEXEC); _ = fcntl(slave, F_SETFD, FD_CLOEXEC)
        let p = Process(), tty = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        p.executableURL = tool; p.arguments = ["--mode", "ask"]; p.environment = env; p.currentDirectoryURL = a.workDir
        p.standardInput = tty; p.standardOutput = tty; p.standardError = tty
        let ran = (try? p.run()) != nil
        close(slave)
        guard ran else { throw Failure.notRunnable }
        defer { if p.isRunning { _ = stop(p, after: 0) }; drain(master, p) }

        func type(_ s: String) { _ = s.withCString { write(master, $0, strlen($0)) } }
        enum Step { case starting, trusted, menu, result }
        var step = Step.starting, seen = Data(), since = Date(), quiet = Date()
        let end = Date() + 45
        func next(_ s: Step) { step = s; seen = Data(); since = Date() }
        while Date() < end {
            if let d = chunk(master, wait: 200) {
                guard !d.isEmpty else { throw Failure.format } // 스스로 끝났다
                seen.append(d); quiet = Date()
                // 터미널인지 묻는 신호에 답한다.
                if d.range(of: Data("\u{1B}[6n".utf8)) != nil { type("\u{1B}[1;1R") }
                if d.range(of: Data("\u{1B}[c".utf8)) != nil { type("\u{1B}[?1;2c") }
            }
            let text = plain(seen)
            switch step {
            case .starting where text.contains("Trust this workspace"): type("a"); next(.trusted) // 앱이 만든 빈 폴더
            case .starting, .trusted:
                if text.contains("Cursor Agent"), !text.contains("Workspace Trust Required"), Date().timeIntervalSince(quiet) > 0.8 { type("/usage"); next(.menu) }
            case .menu:
                if text.contains("on-demand usage") { type("\r"); next(.result) } else if Date().timeIntervalSince(since) > 8 { throw Failure.format }
            case .result:
                if let u = parse(text) { return u }
                if Date().timeIntervalSince(since) > 20 { throw Failure.format }
            }
        }
        throw Failure.timeout
    }

    /// 기다려도 없으면 nil, 상대가 끝났으면 빈 데이터
    private static func chunk(_ fd: Int32, wait ms: Int32) -> Data? {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, ms) > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: 65536)
        return Data(buf[0..<max(0, Darwin.read(fd, &buf, buf.count))])
    }

    /// 끝나는 동안 나오는 출력을 받아 주지 않으면 종료가 막힌다.
    private static func drain(_ fd: Int32, _ p: Process) {
        while p.isRunning { if chunk(fd, wait: 100)?.isEmpty == true { usleep(50_000) } }
    }
}
