import Foundation

struct Limit {
    var percent: Double, resetsAt: Date?, updatedAt: Date
    var window = ""
}

/// org: 팀 계정이면 조직 이름, 개인 계정이나 로그아웃 상태면 "", 확인하지 못했으면 nil
struct ClaudeUsage { var fiveHour: Limit?, week: Limit?, fable: Limit?, needsLogin = false, org: String? }

/// 한도가 하나뿐인 서비스(Codex, agy)
struct SingleUsage { var limit: Limit?, needsLogin = false, org: String? }

struct Usage {
    var claude: [ClaudeAccount: ClaudeUsage] = [:]
    var codex = SingleUsage(), agy = SingleUsage()
    /// 연속으로 조회에 실패한 횟수
    var failures: [Service: Int] = [:]
    /// 팀 계정의 조직 이름
    var orgs: [Service: String] = [:]

    /// 한 번의 실패는 일시적일 수 있어 두 번째부터 알린다. 보여줄 값이 없으면 바로 알린다.
    func failed(_ s: Service, hasValue: Bool) -> Bool { failures[s, default: 0] >= (hasValue ? 2 : 1) }
}

private let home = FileManager.default.homeDirectoryForCurrentUser
private func bin(_ name: String) -> URL { home.appendingPathComponent(".local/bin/\(name)") }

/// 계정마다 독립된 설정 폴더를 두고 공식 `claude` CLI가 로그인을 보관하게 한다.
/// 평소 쓰는 ~/.claude 로그인과 섞이지 않고, 앱은 토큰을 읽지 않는다.
enum ClaudeAccount: String, CaseIterable {
    case claude1, claude2

    var dir: URL { Self.dirs[self == .claude1 ? 0 : 1] }

    /// 로그인은 폴더 경로에 묶여 있으므로 이미 있는 폴더는 이름과 상관없이 만든 순서대로 쓰고, 모자란 만큼만 만든다.
    private static let dirs: [URL] = {
        let fm = FileManager.default, base = home.appendingPathComponent("Library/Application Support/PixelDesk/accounts")
        func created(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        var found = ((try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { (created($0), $0.lastPathComponent) < (created($1), $1.lastPathComponent) }
        for a in allCases where found.count < allCases.count {
            let new = base.appendingPathComponent(a.rawValue)
            if !found.contains(where: { $0.lastPathComponent == a.rawValue }) { found.append(new) }
        }
        return found
    }()
    static let cli = bin("claude")

    var env: [String: String] {
        ["HOME": home.path, "USER": NSUserName(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
         "CLAUDE_CONFIG_DIR": dir.path, "DISABLE_AUTOUPDATER": "1"]
    }

    func prepare() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    struct Login { var signedIn: Bool, org = "", identity = "" }

    /// 확인하지 못하면 nil. 개인 요금제에도 조직 이름이 오므로 팀 요금제일 때만 org를 채운다.
    func status() -> Login? {
        prepare()
        guard let d = runTool(Self.cli, ["auth", "status"], env: env, cwd: dir, timeout: 20, anyStatus: true),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let on = j["loggedIn"] as? Bool else { return nil }
        guard on else { return Login(signedIn: false) }
        let team = ["team", "enterprise"].contains(j["subscriptionType"] as? String ?? "")
        return Login(signedIn: true, org: team ? j["orgName"] as? String ?? "" : "",
                     identity: "\(j["orgId"] as? String ?? "") \(j["email"] as? String ?? "")")
    }

    /// `/usage`는 CLI 내부 명령이라 토큰을 소비하지 않는다. 조회에 실패하면 nil.
    func usage() -> ClaudeUsage? {
        guard let login = status() else { return nil }
        guard login.signedIn else { return ClaudeUsage(needsLogin: true, org: "") }
        guard let d = runTool(Self.cli, ["-p", "/usage", "--output-format", "json", "--no-session-persistence",
                                         "--setting-sources", "", "--strict-mcp-config"], env: env, cwd: dir, timeout: 40),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let text = j["result"] as? String else { return nil }
        var u = ClaudeUsageText.parse(text, now: Date())
        u.org = login.org
        return u.fiveHour == nil && u.week == nil ? nil : u
    }
}

/// "Current session: 12% used · 14m of 5h · resets Dec 29 at 3:40pm (Asia/Seoul)" 형식을 읽는다.
enum ClaudeUsageText {
    static func parse(_ text: String, now: Date) -> ClaudeUsage {
        func limit(_ prefix: String) -> Limit? {
            guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
                  let m = line.firstMatch(of: /: (\d+(?:\.\d+)?)% used/), let p = Double(m.1) else { return nil }
            let reset = line.firstMatch(of: /resets (.+?) \(([^)]+)\)/).flatMap { date(String($0.1), zone: String($0.2), now: now) }
            return Limit(percent: p, resetsAt: reset, updatedAt: now)
        }
        return ClaudeUsage(fiveHour: limit("Current session:"), week: limit("Current week (all models):"),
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

/// 앱에서 로그인할 수 있는 서비스. Codex와 agy는 터미널에서 쓰는 로그인을 그대로 공유한다.
enum Service: String, CaseIterable {
    case claude1, claude2, codex, agy

    /// 위젯에 보여줄 계정. 고른 적이 없으면 CLI가 설치된 서비스를 보여주고, 두 번째 Claude는 로그인 폴더가 있을 때만 켠다.
    static var shown: Set<Service> {
        get {
            if let saved = UserDefaults.standard.stringArray(forKey: "accounts") { return Set(saved.compactMap(Service.init)) }
            let fm = FileManager.default
            return Set(allCases.filter { s in
                fm.isExecutableFile(atPath: bin(s.claude == nil ? s.rawValue : "claude").path)
                    && (s != .claude2 || fm.fileExists(atPath: ClaudeAccount.claude2.dir.path))
            })
        }
        set { UserDefaults.standard.set(allCases.filter(newValue.contains).map(\.rawValue), forKey: "accounts") }
    }

    /// 메뉴에 쓰는 이름
    var title: String {
        switch self {
        case .claude1: return "Claude 1"
        case .claude2: return "Claude 2"
        case .codex: return "Codex"
        case .agy: return "agy"
        }
    }
    /// 개인 계정일 때 화면에 쓰는 이름
    var name: String { claude != nil ? "CLAUDE" : rawValue.uppercased() }
    var claude: ClaudeAccount? { ClaudeAccount(rawValue: rawValue) }

    /// 공식 CLI가 브라우저를 열고, 끝나면 로그인을 스스로 저장한다.
    func loginProcess() -> Process {
        let p = Process()
        if let a = claude {
            a.prepare()
            p.executableURL = ClaudeAccount.cli; p.arguments = ["auth", "login", "--claudeai"]
            p.environment = a.env; p.currentDirectoryURL = a.dir
        } else {
            p.executableURL = bin(rawValue); p.arguments = ["login"]
            p.currentDirectoryURL = home
        }
        p.standardInput = Pipe(); p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        return p
    }

    /// 확인하지 못하면 nil
    func signedIn() -> Bool? {
        switch self {
        case .claude1, .claude2: return claude!.status()?.signedIn
        case .codex: return exitCode(bin("codex"), ["login", "status"], timeout: 20).map { $0 == 0 }
        case .agy: return exitCode(bin("agy"), ["login", "--status"], timeout: 20).map { $0 == 0 }
        }
    }
}

enum CodexReader {
    static func usage() -> SingleUsage? {
        if let u = read() { return u }
        return Service.codex.signedIn() == false ? SingleUsage(needsLogin: true, org: "") : nil
    }

    /// 공식 `codex app-server`에 한도와 워크스페이스 이름을 물어본다. 토큰을 소비하지 않는다.
    static func read() -> SingleUsage? {
        let p = Process(), input = Pipe(), out = Pipe()
        p.executableURL = bin("codex"); p.arguments = ["app-server"]
        p.currentDirectoryURL = home
        p.standardInput = input; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: kill)
        defer { kill.cancel(); if p.isRunning { p.terminate() }; p.waitUntilExit() }
        func send(_ s: String) { try? input.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8)) }
        send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"pixeldesk","version":"1.0"}}}"#)
        var buf = Data(), limit: Limit?, account: [String: Any]?
        while true {
            let chunk = out.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 10) {
                let line = buf[buf.startIndex..<nl]
                buf = Data(buf[(nl + 1)...])
                guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = j["id"] as? Int else { continue }
                if id == 1 {
                    send(#"{"method":"initialized"}"#)
                    send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                    send(#"{"id":3,"method":"account/read","params":{}}"#)
                } else if id == 2 {
                    limit = parse(j)
                    if limit == nil { return nil }
                } else if id == 3 {
                    account = j
                }
                if let limit, let account { return SingleUsage(limit: limit, org: org(account)) }
            }
        }
    }

    /// 팀 워크스페이스 이름. 개인 요금제면 "", 응답이 오류면 nil.
    static func org(_ j: [String: Any]) -> String? {
        guard let a = (j["result"] as? [String: Any])?["account"] as? [String: Any] else { return nil }
        let personal = ["free", "go", "plus", "pro", "prolite"].contains(a["planType"] as? String ?? "free")
        return personal ? "" : a["workspaceName"] as? String ?? ""
    }

    /// 요금제에 따라 짧은 한도가 함께 올 수 있어 주간 한도만 고른다.
    static func parse(_ j: [String: Any]) -> Limit? {
        guard let r = (j["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return nil }
        for k in ["primary", "secondary"] {
            guard let w = r[k] as? [String: Any], let p = w["usedPercent"] as? Double,
                  w["windowDurationMins"] as? Double == 10080 else { continue }
            return Limit(percent: p, resetsAt: (w["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:)), updatedAt: Date())
        }
        return nil
    }
}

enum AgyReader {
    static func usage() -> SingleUsage? {
        if let l = read() { return SingleUsage(limit: l, org: "") } // agy는 개인 요금제만 있고 조직 이름을 주지 않는다
        return Service.agy.signedIn() == false ? SingleUsage(needsLogin: true, org: "") : nil
    }

    static func read() -> Limit? {
        guard let data = runTool(bin("agy"), ["--no-server", "--log-file", "/dev/null", "usage", "--json"], timeout: 30),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = (j["command"] as? [String: Any])?["data"] as? [String: Any],
              let groups = d["groups"] as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()
        let all = groups.flatMap { $0["buckets"] as? [[String: Any]] ?? [] }.compactMap { b -> Limit? in
            guard let f = b["remaining_fraction"] as? Double else { return nil }
            let w = b["window"] as? String ?? ""
            return Limit(percent: (1 - f) * 100, resetsAt: (b["reset_time"] as? String).flatMap { iso.date(from: $0) },
                         updatedAt: Date(), window: w == "weekly" ? "WEEK" : String(w.uppercased().prefix(3)))
        }
        return all.max { $0.percent < $1.percent } // 한도가 여러 개면 가장 많이 쓴 것
    }
}
