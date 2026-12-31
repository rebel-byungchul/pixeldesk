import Foundation

struct Limit: Equatable, Codable {
    var percent: Double, resetsAt: Date?, updatedAt: Date
    var window = ""
    /// 한도 대신 금액만 아는 경우(잔액, 이번 달에 쓴 금액)
    var amount: String?
}

/// 한도가 하나뿐인 서비스는 week만 쓴다(기간 이름은 Limit.window).
/// org: 팀 계정이면 조직 이름, 개인 계정이나 로그아웃 상태면 "", 확인하지 못했으면 nil
struct AccountUsage: Equatable { var fiveHour: Limit?, week: Limit?, fable: Limit?, needsLogin = false, missingCLI = false, org: String?
    var limits: [Limit] { [fiveHour, week, fable].compactMap { $0 } }
    /// 한 칸에 하나만 보여줄 때 고르는, 더 많이 쓴 한도
    var main: (limit: Limit, key: String)? {
        if let f = fiveHour, f.percent > week?.percent ?? -1 { return (f, "5h") }
        return week.map { ($0, "week") }
    }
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

/// CLI를 서버로 띄워 JSON-RPC로 묻는다.
enum RPC {
    /// until: 답이 아니라 나중에 오는 이 알림을 기다려 그것을 돌려준다.
    /// 인사(first)를 나눈 뒤 methods를 묻고 같은 순서로 답을 돌려준다. framed: 줄바꿈 대신 Content-Length로 나누는 방식
    static func ask(_ a: Account, _ tool: URL, _ args: [String], first: (String, [String: Any]), then: String? = nil,
                    _ methods: [String], params: [String: Any] = [:], until: String? = nil, framed: Bool = false, timeout: TimeInterval = 20) throws -> [[String: Any]] {
        let start = Date(), p = Process(), input = Pipe(), out = Pipe()
        p.executableURL = tool; p.arguments = args
        p.environment = a.env(tool); p.currentDirectoryURL = a.workDir
        p.standardInput = input; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { throw Failure.notRunnable }
        let limit = stop(p, after: timeout)
        defer { limit.cancel(); if p.isRunning { _ = stop(p, after: 0) }; p.waitUntilExit() }
        func send(_ id: Int?, _ method: String, _ params: [String: Any]?) {
            var m: [String: Any] = ["jsonrpc": "2.0", "method": method]
            m["id"] = id; m["params"] = params
            guard let d = try? JSONSerialization.data(withJSONObject: m, options: .withoutEscapingSlashes) else { return }
            try? input.fileHandleForWriting.write(contentsOf: framed ? Data("Content-Length: \(d.count)\r\n\r\n".utf8) + d : d + [10])
        }
        send(1, first.0, first.1)
        var buf = Data(), answers: [Int: [String: Any]] = [:]
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { throw Date().timeIntervalSince(start) >= timeout ? Failure.timeout : .format }
            buf.append(chunk)
            while let message = next(&buf, framed) {
                // method가 있으면 답이 아니라 서버가 보낸 알림이나 요청이다.
                let j = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any] ?? [:]
                if let until, j["method"] as? String == until { return [j] }
                guard j["method"] == nil, let id = j["id"] as? Int else { continue }
                if id == 1 {
                    if let then { send(nil, then, nil) }
                    for (i, m) in methods.enumerated() { send(i + 2, m, params) }
                } else {
                    if until != nil { if j["error"] != nil { throw Failure.format }; continue }
                    answers[id - 2] = j
                    if answers.count == methods.count { return methods.indices.compactMap { answers[$0] } }
                }
            }
        }
    }

    /// 다 도착한 메시지 하나를 버퍼에서 꺼낸다.
    static func next(_ buf: inout Data, _ framed: Bool) -> Data? {
        guard let cut = buf.range(of: Data((framed ? "\r\n\r\n" : "\n").utf8)) else { return nil }
        let head = buf[buf.startIndex..<cut.lowerBound]
        guard framed else { buf = Data(buf[cut.upperBound...]); return Data(head) }
        let n = String(decoding: head, as: UTF8.self).firstMatch(of: /(?i)content-length: *(\d+)/).flatMap { Int($0.1) } ?? 0
        guard buf.distance(from: cut.upperBound, to: buf.endIndex) >= n else { return nil }
        let end = cut.upperBound + n, body = Data(buf[cut.upperBound..<end])
        buf = Data(buf[end...])
        return body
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

    /// 공식 `codex app-server`에 물어본다.
    private static func ask(_ a: Account, _ tool: URL, _ methods: [String]) throws -> [[String: Any]] {
        try RPC.ask(a, tool, ["app-server"], first: ("initialize", ["clientInfo": ["name": "pixeldesk", "version": "1.0"]]), then: "initialized", methods)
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
