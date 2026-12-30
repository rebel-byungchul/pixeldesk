import Foundation

/// 위젯이 보여줄 수 있는 계정 하나. id는 로그인 폴더 이름이기도 하다.
struct Account: Hashable {
    enum Kind: String, CaseIterable {
        case claude, codex, agy
        var title: String { self == .agy ? "agy" : rawValue.capitalized }
        var logo: Logo { self == .claude ? .claude : self == .codex ? .openAI : .antigravity }

        /// 로그인을 다른 폴더에 두게 하는 환경 변수. agy에는 없어서 터미널 로그인 하나만 쓸 수 있다.
        var folderKey: String? { self == .claude ? "CLAUDE_CONFIG_DIR" : self == .codex ? "CODEX_HOME" : nil }
        var login: [String] { self == .claude ? ["auth", "login", "--claudeai"] : ["login"] }
        var logout: [String] { self == .claude ? ["auth", "logout"] : ["logout"] }
    }
    let kind: Kind, id: String

    /// 터미널에서 쓰는 로그인을 그대로 공유하는 계정. 서비스마다 하나이고, 나머지는 전용 폴더에 따로 로그인한다.
    var shared: Bool { id == kind.rawValue }
    var dir: URL { supportDir.appendingPathComponent("accounts/\(id)") }
    var logo: Logo { kind.logo }
    var cli: URL? { CLI.find(kind.rawValue) }

    /// 로그인은 공식 CLI가 이 폴더(또는 폴더에 묶인 키체인 항목)에 보관하고, 앱은 토큰을 읽지 않는다.
    func env(_ tool: URL) -> [String: String] {
        let e = ProcessInfo.processInfo.environment
        var r = ["HOME": home.path, "USER": NSUserName(), "PATH": CLI.path(for: tool), "DISABLE_AUTOUPDATER": "1"]
        for (k, v) in e where ["TMPDIR", "LANG", "SSL_CERT_FILE", "NODE_EXTRA_CA_CERTS"].contains(k) || k.lowercased().hasSuffix("_proxy") { r[k] = v }
        if let k = kind.folderKey { r[k] = shared ? e[k] : dir.path }
        return r
    }

    var workDir: URL { shared ? home : dir }

    func prepare() {
        guard !shared else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// 공식 CLI가 브라우저를 열고, 끝나면 로그인을 스스로 저장한다.
    func loginProcess(_ tool: URL) -> Process {
        prepare()
        let p = Process()
        p.executableURL = tool
        p.arguments = kind.login
        p.environment = env(tool); p.currentDirectoryURL = workDir
        p.standardInput = Pipe(); p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        return p
    }

    func logout() {
        guard !shared, let tool = cli else { return }
        _ = try? runTool(tool, kind.logout, env: env(tool), cwd: workDir, timeout: 20)
    }

    /// signedIn: 로그인했는지. identity: 같은 계정인지 비교할 값, 알 수 없으면 ""
    struct Login: Equatable { var signedIn: Bool, org = "", identity = "" }

    func login() throws -> Login {
        guard let tool = cli else { throw Failure.notRunnable }
        prepare()
        if kind == .claude { return try ClaudeReader.status(self, tool) }
        guard let code = exitCode(tool, kind == .codex ? ["login", "status"] : ["login", "--status"], env: env(tool), timeout: 20) else { throw Failure.timeout }
        guard code == 0 else { return Login(signedIn: false) }
        return Login(signedIn: true, identity: kind == .codex ? (try? CodexReader.identity(self, tool)) ?? "" : "")
    }

    /// knownOrg: 지난 조회에서 확인한 조직 이름. 터미널 로그인은 앱 밖에서 바뀔 수 있어 매번 새로 확인한다.
    func usage(knownOrg: String? = nil) throws -> AccountUsage {
        guard let tool = cli else { return AccountUsage(missingCLI: true) }
        prepare()
        do {
            switch kind {
            case .claude: return try ClaudeReader.usage(self, tool, knownOrg: shared ? nil : knownOrg)
            case .codex: return try CodexReader.read(self, tool)
            case .agy: return try AgyReader.read(self, tool)
            }
        } catch {
            if kind != .claude, (try? login())?.signedIn == false { return AccountUsage(needsLogin: true, org: "") }
            throw error
        }
    }
}

/// 계정 목록, 숨긴 계정, 별명. UserDefaults에 저장한다.
struct AccountList: Equatable {
    var all: [Account] = [], hidden: Set<String> = [], aliases: [String: String] = [:]
    /// 방금 추가해 아직 로그인을 마치지 않은 계정. 위젯에 보이지 않고 저장하지도 않으며, 로그인을 그만두면 사라진다.
    var fresh: Set<String> = []

    var shown: [Account] { all.filter { !hidden.contains($0.id) && !fresh.contains($0.id) } }
    func of(_ k: Account.Kind) -> [Account] { all.filter { $0.kind == k } }

    /// 메뉴에 쓰는 이름. 같은 서비스가 여럿이면 번호를 붙인다.
    func title(_ a: Account) -> String {
        let peers = of(a.kind)
        return a.kind.title + (peers.count > 1 ? " \(peers.firstIndex(of: a)! + 1)" : "") + (aliases[a.id].map { " · \($0)" } ?? "")
    }

    /// 터미널 로그인은 서비스마다 하나, 따로 로그인하는 계정은 CLI가 지원하면 몇 개든 된다.
    func canAdd(_ k: Account.Kind, shared: Bool) -> Bool {
        shared ? !all.contains { $0.kind == k && $0.shared } : k.folderKey != nil
    }

    /// taken: 목록에 없어도 이미 쓰인 폴더 이름
    mutating func add(_ k: Account.Kind, shared: Bool, taken: Set<String> = []) -> Account {
        let used = Set(all.map(\.id)).union(taken)
        let a = Account(kind: k, id: shared ? k.rawValue : (1...).lazy.map { "\(k.rawValue)-\($0)" }.first { !used.contains($0) }!)
        all.append(a)
        // 화면과 메뉴의 순서: Claude, Codex, agy
        all = Account.Kind.allCases.flatMap(of)
        return a
    }

    mutating func remove(_ a: Account) { all.removeAll { $0 == a }; hidden.remove(a.id); fresh.remove(a.id); aliases[a.id] = nil }

    static var folders: [URL] {
        let fm = FileManager.default
        func created(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return ((try? fm.contentsOfDirectory(at: supportDir.appendingPathComponent("accounts"),
                                             includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { (created($0), $0.lastPathComponent) < (created($1), $1.lastPathComponent) }
    }

    static func parse(_ saved: [String], hidden: [String]) -> AccountList {
        AccountList(all: saved.compactMap { s in
            let p = s.split(separator: "/", maxSplits: 1).map(String.init)
            guard p.count == 2, let k = Account.Kind(rawValue: p[0]), !p[1].contains("/"), !p[1].hasPrefix(".") else { return nil }
            return Account(kind: k, id: p[1])
        }, hidden: Set(hidden))
    }

    static func load() -> AccountList {
        let d = UserDefaults.standard
        if let saved = d.stringArray(forKey: "accountList") {
            var l = parse(saved, hidden: d.stringArray(forKey: "hiddenAccounts") ?? [])
            l.aliases = d.dictionary(forKey: "aliases") as? [String: String] ?? [:]
            return l
        }
        // 처음 실행: 이미 로그인해 둔 Claude 폴더와, 설치된 CLI의 터미널 로그인으로 목록을 만든다.
        var l = AccountList(all: folders.map { Account(kind: .claude, id: $0.lastPathComponent) })
        for k in Account.Kind.allCases where l.of(k).isEmpty && CLI.find(k.rawValue) != nil { _ = l.add(k, shared: true) }
        // 이전 버전에서 고른 계정(claude1, claude2, codex, agy)
        if let old = d.stringArray(forKey: "accounts") {
            for (i, a) in l.of(.claude).enumerated() where !old.contains("claude\(i + 1)") { l.hidden.insert(a.id) }
            for a in l.all where a.kind != .claude && !old.contains(a.id) { l.hidden.insert(a.id) }
        }
        l.save()
        return l
    }

    func save() {
        UserDefaults.standard.set(all.filter { !fresh.contains($0.id) }.map { "\($0.kind.rawValue)/\($0.id)" }, forKey: "accountList")
        UserDefaults.standard.set(hidden.sorted(), forKey: "hiddenAccounts")
        UserDefaults.standard.set(aliases, forKey: "aliases")
    }
}
