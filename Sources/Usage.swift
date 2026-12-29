import Foundation

struct Limit: Equatable, Codable {
    var percent: Double, resetsAt: Date?, updatedAt: Date
    var window = ""
}

/// Codex와 agy는 한도가 하나뿐이라 week만 쓴다(기간 이름은 Limit.window).
/// org: 팀 계정이면 조직 이름, 개인 계정이나 로그아웃 상태면 "", 확인하지 못했으면 nil
struct AccountUsage: Equatable { var fiveHour: Limit?, week: Limit?, fable: Limit?, needsLogin = false, missingCLI = false, org: String?
    var limits: [Limit] { [fiveHour, week, fable].compactMap { $0 } }
}

/// 모두 계정 id로 찾는다.
struct Usage: Equatable {
    var values: [String: AccountUsage] = [:]
    /// 연속으로 조회에 실패한 횟수
    var failures: [String: Int] = [:]
    /// 팀 계정의 조직 이름
    var orgs: [String: String] = [:]

    /// 한 번의 실패는 일시적일 수 있어 두 번째부터 알린다. 보여줄 값이 없으면 바로 알린다.
    func failed(_ id: String) -> Bool { failures[id, default: 0] >= (values[id] != nil ? 2 : 1) }
}

enum ClaudeReader {
    /// 개인 요금제에도 조직 이름이 오므로 팀 요금제일 때만 org를 채운다.
    static func status(_ a: Account, _ tool: URL) throws -> Account.Login {
        a.prepare()
        let d = try runTool(tool, ["auth", "status"], env: a.env(tool), cwd: a.workDir, timeout: 20, anyStatus: true)
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let on = j["loggedIn"] as? Bool else { throw Failure.format }
        guard on else { return Account.Login(signedIn: false) }
        let team = ["team", "enterprise"].contains(j["subscriptionType"] as? String ?? "")
        return Account.Login(signedIn: true, org: team ? j["orgName"] as? String ?? "" : "",
                     identity: "\(j["orgId"] as? String ?? "") \(j["email"] as? String ?? "")")
    }

    /// 조직 이름을 이미 알면(knownOrg) 로그인 확인을 건너뛰고, 조회가 안 될 때만 확인한다.
    static func usage(_ a: Account, _ tool: URL, knownOrg: String?) throws -> AccountUsage {
        var failure: Error?
        if let knownOrg {
            do { var u = try limits(a, tool); u.org = knownOrg; return u } catch { failure = error }
        }
        let login = try status(a, tool)
        guard login.signedIn else { return AccountUsage(needsLogin: true, org: "") }
        if let failure { throw failure }
        var u = try limits(a, tool)
        u.org = login.org
        return u
    }

    /// `/usage`는 CLI 내부 명령이라 토큰을 소비하지 않는다.
    private static func limits(_ a: Account, _ tool: URL) throws -> AccountUsage {
        let d = try runTool(tool, ["-p", "/usage", "--output-format", "json", "--no-session-persistence",
                                   "--setting-sources", "", "--strict-mcp-config"], env: a.env(tool), cwd: a.workDir, timeout: 40)
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let text = j["result"] as? String else { throw Failure.format }
        let u = ClaudeUsageText.parse(text, now: Date())
        if u.fiveHour == nil && u.week == nil { throw Failure.format }
        return u
    }
}

/// "Current session: 12% used · 14m of 5h · resets Dec 29 at 3:40pm (Asia/Seoul)" 형식을 읽는다.
enum ClaudeUsageText {
    static func parse(_ text: String, now: Date) -> AccountUsage {
        func limit(_ prefix: String) -> Limit? {
            guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
                  let m = line.firstMatch(of: /: (\d+(?:\.\d+)?)% used/), let p = Double(m.1) else { return nil }
            let reset = line.firstMatch(of: /resets (.+?) \(([^)]+)\)/).flatMap { date(String($0.1), zone: String($0.2), now: now) }
            return Limit(percent: p, resetsAt: reset, updatedAt: now)
        }
        return AccountUsage(fiveHour: limit("Current session:"), week: limit("Current week (all models):"),
                           fable: limit("Current week (Fable):"))
    }

    static func date(_ s: String, zone: String, now: Date) -> Date? {
        guard let tz = TimeZone(identifier: zone) else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.calendar = cal
        f.amSymbol = "am"; f.pmSymbol = "pm"
        for time in ["h:mma", "ha"] {
            f.dateFormat = "MMM d, yyyy 'at' " + time
            if let d = f.date(from: s) { return d }
            // 연도나 날짜가 생략되면 지금 이후 가장 가까운 시각으로 본다.
            let shorter: [(String, Set<Calendar.Component>)] = [("MMM d 'at' " + time, [.month, .day, .hour, .minute]),
                                                                (time, [.hour, .minute])]
            for (format, parts) in shorter {
                f.dateFormat = format
                if let d = f.date(from: s) {
                    return cal.nextDate(after: now.addingTimeInterval(-300), matching: cal.dateComponents(parts, from: d), matchingPolicy: .nextTime)
                }
            }
        }
        return nil
    }
}

enum CodexReader {
    /// 토큰을 소비하지 않는다.
    static func read(_ a: Account, _ tool: URL) throws -> AccountUsage {
        let r = try ask(a, tool, ["account/rateLimits/read", "account/read"])
        guard let weekly = parse(r[0]) else { throw Failure.format }
        return AccountUsage(week: weekly, org: org(r[1]))
    }

    static func identity(_ a: Account, _ tool: URL) throws -> String { identity(try ask(a, tool, ["account/read"])[0]) }

    static func identity(_ j: [String: Any]) -> String {
        guard let a = (j["result"] as? [String: Any])?["account"] as? [String: Any], let mail = a["email"] as? String else { return "" }
        return "\(a["workspaceName"] as? String ?? "") \(mail)"
    }

    /// 공식 `codex app-server`에 차례로 물어보고 같은 순서로 답을 돌려준다.
    private static func ask(_ a: Account, _ tool: URL, _ methods: [String]) throws -> [[String: Any]] {
        let start = Date(), timeout = 20.0
        let p = Process(), input = Pipe(), out = Pipe()
        p.executableURL = tool; p.arguments = ["app-server"]
        p.environment = a.env(tool); p.currentDirectoryURL = a.workDir
        p.standardInput = input; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { throw Failure.notRunnable }
        let limit = stop(p, after: timeout)
        defer { limit.cancel(); if p.isRunning { _ = stop(p, after: 0) }; p.waitUntilExit() }
        func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
        send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"pixeldesk","version":"1.0"}}}"#)
        var buf = Data(), answers: [Int: [String: Any]] = [:]
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { throw Date().timeIntervalSince(start) >= timeout ? Failure.timeout : .format }
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 10) {
                let line = buf[buf.startIndex..<nl]
                buf = Data(buf[(nl + 1)...])
                guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = j["id"] as? Int else { continue }
                if id == 1 {
                    send(#"{"method":"initialized"}"#)
                    for (i, m) in methods.enumerated() { send(#"{"id":\#(i + 2),"method":"\#(m)","params":{}}"#) }
                } else {
                    answers[id - 2] = j
                    if answers.count == methods.count { return methods.indices.compactMap { answers[$0] } }
                }
            }
        }
    }

    /// 팀 워크스페이스 이름. 개인 요금제면 "", 응답이 오류면 nil.
    static func org(_ j: [String: Any]) -> String? {
        guard let a = (j["result"] as? [String: Any])?["account"] as? [String: Any] else { return nil }
        let personal = ["free", "go", "plus", "pro", "prolite"].contains(a["planType"] as? String ?? "free")
        return personal ? "" : a["workspaceName"] as? String ?? ""
    }

    /// 주간 한도를 고르고, 주간 한도가 없는 요금제면 가장 긴 것을 쓴다.
    static func parse(_ j: [String: Any]) -> Limit? {
        guard let r = (j["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return nil }
        let all = ["primary", "secondary"].compactMap { k -> (Double, Limit)? in
            guard let w = r[k] as? [String: Any], let p = w["usedPercent"] as? Double, let m = w["windowDurationMins"] as? Double else { return nil }
            let name = m == 10080 ? "WEEK" : m >= 1440 ? "\(Int(m / 1440))D" : "\(Int(m / 60))H"
            return (m, Limit(percent: p, resetsAt: (w["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:)), updatedAt: Date(), window: name))
        }
        return (all.first { $0.0 == 10080 } ?? all.max { $0.0 < $1.0 })?.1
    }
}

enum AgyReader {
    static func read(_ a: Account, _ tool: URL) throws -> AccountUsage {
        let data = try runTool(tool, ["--no-server", "--log-file", "/dev/null", "usage", "--json"], env: a.env(tool), timeout: 30)
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = (j["command"] as? [String: Any])?["data"] as? [String: Any],
              let groups = d["groups"] as? [[String: Any]] else { throw Failure.format }
        let iso = ISO8601DateFormatter()
        let all = groups.flatMap { $0["buckets"] as? [[String: Any]] ?? [] }.compactMap { b -> Limit? in
            guard let f = b["remaining_fraction"] as? Double else { return nil }
            let w = b["window"] as? String ?? ""
            return Limit(percent: (1 - f) * 100, resetsAt: (b["reset_time"] as? String).flatMap { iso.date(from: $0) },
                         updatedAt: Date(), window: w == "weekly" ? "WEEK" : String(w.uppercased().prefix(3)))
        }
        // 한도가 여러 개면 가장 많이 쓴 것. agy는 조직 이름을 주지 않는다.
        guard let most = all.max(by: { $0.percent < $1.percent }) else { throw Failure.format }
        return AccountUsage(week: most, org: "")
    }
}
