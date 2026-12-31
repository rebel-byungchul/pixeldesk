import AppKit

/// 베타: 이 Mac에 저장된 Claude Code 대화를 다른 Claude 계정이나 Codex에서 이어서 연다. 원본은 바꾸지 않는다.
struct Conversation: Equatable {
    var file: URL, folder: String, title: String, at: Date
    /// 마지막으로 읽은 대화의 길이. 새 계정이 처음에 이만큼 다시 읽는다. 모르면 0
    var tokens: Int
    /// 대화를 가진 계정의 설정 폴더
    var owner: URL

    var id: String { file.deletingPathExtension().lastPathComponent }
    var project: String { folder == home.path ? "~" : (folder as NSString).lastPathComponent }

    /// 최근 사흘 동안 쓴 대화를 새것부터
    static func recent(_ accounts: [Account], now: Date = Date(), limit: Int = 8) -> [Conversation] {
        let fm = FileManager.default, keys: [URLResourceKey] = [.contentModificationDateKey]
        var found: [(URL, Date, URL)] = []
        for owner in [claudeHome] + accounts.filter({ $0.kind == .claude && !$0.shared }).map(\.dir) {
            for project in (try? fm.contentsOfDirectory(at: owner.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? [] {
                for f in (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: keys)) ?? [] where f.pathExtension == "jsonl" {
                    if let at = try? f.resourceValues(forKeys: Set(keys)).contentModificationDate, now.timeIntervalSince(at) < 3 * 86400 { found.append((f, at, owner)) }
                }
            }
        }
        return found.sorted { $0.1 > $1.1 }.lazy.compactMap { read($0.0, at: $0.1, owner: $0.2) }.prefix(limit).map { $0 }
    }

    /// 파일이 수십 MB일 수 있어 앞뒤만 읽는다. 폴더를 알 수 없으면 이어갈 수 없으므로 nil
    static func read(_ f: URL, at: Date, owner: URL) -> Conversation? {
        guard let h = try? FileHandle(forReadingFrom: f) else { return nil }
        defer { try? h.close() }
        let part = 256 * 1024, size = (try? h.seekToEnd()) ?? 0
        func text(from: UInt64) -> String { try? h.seek(toOffset: from); return String(decoding: (try? h.read(upToCount: part)) ?? Data(), as: UTF8.self) }
        let head = text(from: 0), tail = size > UInt64(part) ? text(from: size - UInt64(part)) : head
        guard let folder = value("cwd", head, last: false) ?? value("cwd", tail, last: false) else { return nil }
        let title = value("customTitle", tail) ?? value("aiTitle", tail) ?? value("lastPrompt", tail) ?? ""
        let usage = tail.range(of: #""usage":{"#, options: .backwards).map { String(tail[$0.lowerBound...].prefix(600)) } ?? ""
        let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].reduce(0) { n, k in
            n + (usage.range(of: "\"\(k)\":").flatMap { Int(usage[$0.upperBound...].prefix { $0.isNumber }) } ?? 0)
        }
        return Conversation(file: f, folder: folder, title: title.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", at: at, tokens: tokens, owner: owner)
    }

    /// 대화 내용 속의 따옴표는 \"로 적히므로 이 모양은 기록 항목의 이름에만 맞는다.
    private static func value(_ key: String, _ text: String, last: Bool = true) -> String? {
        guard let r = text.range(of: "\"\(key)\":\"", options: last ? .backwards : []) else { return nil }
        var end = r.upperBound, escaped = false
        while end < text.endIndex, escaped || text[end] != "\"" { escaped = !escaped && text[end] == "\\"; end = text.index(after: end) }
        guard end < text.endIndex else { return nil }
        let v = try? JSONSerialization.jsonObject(with: Data("\"\(text[r.upperBound..<end])\"".utf8), options: .fragmentsAllowed) as? String
        return v.flatMap { $0.isEmpty ? nil : $0 }
    }
}

enum Handoff {
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "handoff") }
        set { UserDefaults.standard.set(newValue, forKey: "handoff") }
    }

    /// 대화를 가진 계정을 뺀 Claude와 Codex 계정
    static func targets(_ c: Conversation, _ list: AccountList) -> [Account] {
        list.all.filter { !list.fresh.contains($0.id) && ($0.kind == .codex || $0.kind == .claude && ($0.shared ? claudeHome : $0.dir) != c.owner) }
    }

    /// 터미널에서 실행할 줄들. Codex는 먼저 대화를 옮겨 넣는다.
    static func script(_ c: Conversation, to a: Account, _ tool: URL) throws -> String {
        let q = Terminal.quote
        var lines = ["cd \(q(c.folder)) || exit 1"]
        if let k = a.kind.folderKey, !a.shared { lines.append("export \(k)=\(q(a.dir.path))") }
        guard a.kind == .claude else {
            return (lines + ["exec \(q(tool.path)) resume \(q(try importToCodex(c, a, tool)))"]).joined(separator: "\n")
        }
        var command = "exec \(q(tool.path)) --resume \(q(c.file.path)) --fork-session"
        if !a.shared {
            // 키가 환경에 있으면 고른 계정 대신 그 키로 쓰게 된다.
            lines.append("unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN")
            let settings = claudeHome.appendingPathComponent("settings.json").path
            if FileManager.default.fileExists(atPath: settings) { command += " --settings \(q(settings))" }
        }
        return (lines + [command]).joined(separator: "\n")
    }

    /// Codex의 공식 가져오기. 같은 대화는 한 번만 받고 ~/.claude 안의 것만 받으므로, 새 번호를 붙인 사본을 잠깐 만들어 넘긴다.
    static func importToCodex(_ c: Conversation, _ a: Account, _ tool: URL) throws -> String {
        let fm = FileManager.default, id = UUID().uuidString.lowercased()
        let dir = claudeHome.appendingPathComponent("projects/\(c.file.deletingLastPathComponent().lastPathComponent)"), copy = dir.appendingPathComponent("\(id).jsonl")
        let existed = fm.fileExists(atPath: dir.path)
        var data = try Data(contentsOf: c.file)
        let old = Data(c.id.utf8), new = Data(id.utf8)
        guard old.count == new.count else { throw Failure.format }
        var from = data.startIndex
        while let r = data.range(of: old, in: from..<data.endIndex) { data.replaceSubrange(r, with: new); from = r.upperBound }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: copy); if !existed { rmdir(dir.path) } }
        guard fm.createFile(atPath: copy.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Failure.format }
        let item: [String: Any] = ["itemType": "SESSIONS", "description": "PixelDesk", "cwd": NSNull(),
                                   "details": ["sessions": [["path": copy.path, "cwd": c.folder, "title": c.title.isEmpty ? NSNull() : c.title as Any]]]]
        let done = try RPC.ask(a, tool, ["app-server"], first: ("initialize", ["clientInfo": ["name": "pixeldesk", "version": "1.0"], "capabilities": ["experimentalApi": true]]),
                               then: "initialized", ["externalAgentConfig/import"], params: ["migrationItems": [item]], until: "externalAgentConfig/import/completed", timeout: 60)[0]
        let results = (done["params"] as? [String: Any])?["itemTypeResults"] as? [[String: Any]] ?? []
        guard let t = results.flatMap({ $0["successes"] as? [[String: Any]] ?? [] }).compactMap({ $0["target"] as? String }).first,
              t.wholeMatch(of: /[A-Za-z0-9\-]+/) != nil else { throw Failure.format }
        return t
    }
}

let claudeHome = home.appendingPathComponent(".claude")

/// 터미널 창에서 명령을 실행한다.
enum Terminal {
    static var opener = "/usr/bin/open"
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// 실행할 파일을 만든다. 로그인 폴더와 대화 경로가 들어가므로 본인만 읽을 수 있게 한다.
    static func write(_ name: String, tool: URL, _ body: String) throws -> URL {
        let dir = supportDir.appendingPathComponent("login"), f = dir.appendingPathComponent("\(name).command")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try "#!/bin/bash\nclear\nexport PATH=\(quote(CLI.path(for: tool))):\"$PATH\"\n\(body)\n".write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.path)
        return f
    }
}

extension App: NSMenuDelegate {
    func handoffItem() -> NSMenuItem {
        let i = NSMenuItem(title: tr("Continue Conversation (Beta)", "대화 이어서 하기 (베타)"), action: nil, keyEquivalent: "")
        let m = NSMenu(); m.delegate = self; m.autoenablesItems = false; i.submenu = m
        return i
    }

    /// 열 때만 대화를 찾으므로 평소에는 아무 일도 하지 않는다.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let now = Date(), f = RelativeDateTimeFormatter(); f.unitsStyle = .short; f.locale = Locale(identifier: tr("en_US", "ko_KR"))
        for c in Conversation.recent(state.accounts.all) {
            let name = c.title.isEmpty ? c.project : "\(c.project) · \(c.title.count > 36 ? c.title.prefix(35) + "…" : c.title)"
            let item = m.addItem(withTitle: "\(name)  (\(f.localizedString(for: c.at, relativeTo: now)))", action: nil, keyEquivalent: ""), sub = NSMenu()
            for a in Handoff.targets(c, state.accounts) {
                let t = sub.addItem(withTitle: [accountName(a), used(a)].filter { !$0.isEmpty }.joined(separator: "  –  "), action: #selector(pickHandoff), keyEquivalent: "")
                t.target = self; t.representedObject = Pick(c, a)
            }
            if sub.items.isEmpty { sub.addItem(withTitle: tr("Add another Claude or Codex account first", "먼저 다른 Claude나 Codex 계정을 추가하세요"), action: nil, keyEquivalent: "") }
            item.submenu = sub
        }
        if m.items.isEmpty { m.addItem(withTitle: tr("No Claude Code conversations in the last 3 days", "최근 사흘 동안 쓴 Claude Code 대화가 없음"), action: nil, keyEquivalent: "").isEnabled = false }
    }

    private final class Pick: NSObject { let c: Conversation, a: Account; init(_ c: Conversation, _ a: Account) { self.c = c; self.a = a } }

    func accountName(_ a: Account) -> String {
        state.accounts.title(a) + (state.accounts.aliases[a.id] == nil ? state.usage.orgs[a.id].map { " · \($0)" } ?? "" : "")
    }

    private func used(_ a: Account) -> String {
        let v = state.usage.values[a.id]
        return [(tr("5h", "5시간"), v?.fiveHour), (tr("week", "주간"), v?.week)].compactMap { n, l in l.map { "\(n) \(Int($0.percent.rounded()))%" } }.joined(separator: ", ")
    }

    @objc private func pickHandoff(_ i: NSMenuItem) {
        guard let p = i.representedObject as? Pick else { return }
        let to = accountName(p.a), size = p.c.tokens
        var text = tr("The whole conversation, including any code in it, will be sent to this account. If it belongs to another organization, make sure that is allowed. The original stays as it is, and a copy opens in Terminal.",
                      "대화 속 코드까지 전부 이 계정으로 보냅니다. 다른 조직의 계정이라면 옮겨도 되는지 확인하세요. 원래 대화는 그대로 두고, 복사본을 터미널에서 엽니다.")
        if size > 0 { text += tr(" It starts by reading about \(size / 1000)K tokens again, which counts toward this account's limit.", " 처음에 약 \(size / 1000)K 토큰을 다시 읽으며, 이 계정의 한도에서 나갑니다.") }
        if p.a.kind == .claude, !p.a.shared { text += tr(" The first time, Claude asks for a theme and whether to trust the folder.", " 처음에는 화면 테마와 폴더를 신뢰할지 묻습니다.") }
        confirm(tr("Continue in \(to)?", "\(to)에서 이어서 할까요?"), text, tr("Continue", "이어서 하기")) { self.handOff(p.c, to: p.a) }
    }

    func handOff(_ c: Conversation, to a: Account) {
        guard let tool = a.cli else { return missing(a.kind) }
        queue(a).async {
            let r = Result {
                let f = try Terminal.write("continue", tool: tool, "rm -f \"$0\"\n" + Handoff.script(c, to: a, tool))
                guard exitCode(URL(fileURLWithPath: Terminal.opener), ["-a", "Terminal", f.path], timeout: 20) == 0 else { throw Failure.notRunnable }
            }
            guard case .failure(let e) = r else { return }
            DispatchQueue.main.async { self.alert(tr("Could not continue the conversation", "대화를 이어가지 못했습니다"), (e as? Failure) == .format && a.kind == .codex
                ? tr("Codex did not accept it. Updating Codex may help.", "Codex가 대화를 받지 않았습니다. Codex를 업데이트하면 될 수 있습니다.") : self.reason(e)) }
        }
    }

    func setHandoff(_ on: Bool) { Handoff.on = on; view.menu = contextMenu(); changed() }
}
