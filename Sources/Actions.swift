import AppKit
import SwiftUI

/// 작업 상태를 알려주는 훅. 설정 파일을 고치는 일은 hooks.sh가 맡는다.
enum Hooks {
    static let kinds: [Account.Kind] = [.claude, .codex, .agy]

    static func file(_ k: Account.Kind) -> String { k == .claude ? "~/.claude/settings.json" : k == .codex ? "~/.codex/hooks.json" : "~/.gemini/config/hooks.json" }

    /// folder: 따로 로그인한 계정의 폴더. nil이면 터미널에서 쓰는 기본 폴더.
    static func run(_ command: String, _ k: Account.Kind = .claude, folder: URL? = nil) -> Int32? {
        guard let script = Bundle.main.url(forResource: "hooks", withExtension: "sh") else { return nil }
        return exitCode(script, [command, k.rawValue] + (folder.map { [$0.path] } ?? []), timeout: 10)
    }

    /// 기본 폴더를 먼저 바꾸고, 되면 따로 로그인한 계정들도 똑같이 맞춘다.
    static func apply(_ on: Bool, _ k: Account.Kind, _ accounts: [Account]) -> Int32? {
        let r = run(on ? "install" : "remove", k)
        guard r == 0, k.folderKey != nil else { return r }
        for a in accounts where a.kind == k && !a.shared && FileManager.default.fileExists(atPath: a.dir.path) { _ = run(on ? "install" : "remove", k, folder: a.dir) }
        return r
    }

    /// Codex는 사용자가 /hooks에서 승인한 훅만 실행한다. 아직 승인하지 않은 것이 있으면 true, 알 수 없으면 false.
    static func codexNeedsReview() -> Bool {
        let a = Account(kind: .codex, id: Account.Kind.codex.rawValue)
        guard let tool = a.kind.tool, let r = try? RPC.ask(a, tool, ["app-server"], first: ("initialize", ["clientInfo": ["name": "pixeldesk", "version": "1.0"]]),
                                                         then: "initialized", ["hooks/list"], params: ["cwds": [home.path]]) else { return false }
        return needsReview(r[0])
    }

    static func needsReview(_ j: [String: Any]) -> Bool {
        let data = (j["result"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return data.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            .contains { ($0["command"] as? String)?.contains("PixelDesk/hook.sh") == true && ["untrusted", "modified"].contains($0["trustStatus"] as? String) }
    }
}

/// 설정 창과 오른쪽 클릭 메뉴가 부르는 동작
extension App {
    func contextMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: tr("Settings…", "설정…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        m.addItem(withTitle: tr("Refresh Now", "지금 새로고침"), action: #selector(refreshUsage), keyEquivalent: "").target = self
        if Handoff.on { m.addItem(handoffItem()) }
        if demo { m.addItem(withTitle: tr("Turn Off Demo Mode", "데모 모드 끄기"), action: #selector(endDemo), keyEquivalent: "").target = self }
        m.addItem(.separator())
        m.addItem(withTitle: tr("Quit PixelDesk", "PixelDesk 종료"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return m
    }

    /// 메뉴 막대에는 보이지 않지만, 설정 창에서 복사·붙여넣기 같은 단축키가 동작하려면 필요하다.
    func mainMenu() -> NSMenu {
        let bar = NSMenu(), app = NSMenu(), edit = NSMenu(title: tr("Edit", "편집"))
        app.addItem(withTitle: tr("Settings…", "설정…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: tr("Close", "닫기"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: tr("Quit PixelDesk", "PixelDesk 종료"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: tr("Undo", "실행 취소"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: tr("Cut", "오려두기"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy", "복사"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste", "붙여넣기"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All", "모두 선택"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for sub in [app, edit] { bar.addItem(withTitle: sub.title, action: nil, keyEquivalent: "").submenu = sub }
        return bar
    }

    func setDemo(_ on: Bool) { demo = on; view.menu = contextMenu(); updateTimer(); settings?.model.changed() }
    @objc func endDemo() { setDemo(false) }

    @objc func showSettings() { openSettings(nil) }

    /// 닫으면 창을 버려 평소에는 아무 일도 하지 않게 한다.
    func openSettings(_ tab: SettingsWindow.Tab?) {
        let s = settings ?? SettingsWindow(self) { [weak self] in self?.settings = nil }
        settings = s
        s.show(tab, avoiding: window)
    }

    /// 위젯과 설정 창에 바로 반영한다.
    func changed() {
        if timer != nil { frame() }
        settings?.model.changed()
    }

    func setScreen(_ name: String?) { Placement.screen = name; place(); changed() }
    func setTwelveHour(_ on: Bool) { UserDefaults.standard.set(on, forKey: "twelveHour"); state.twelveHour = on; changed() }
    func setItem(_ item: StatItem?, at i: Int) {
        state.items = StatItem.choose(item, at: i, in: state.items)
        StatItem.chosen = state.items
        nextNetwork = .distantPast; refreshStats(); changed()
    }
    /// 밝기를 고르는 동안은 낮에도 위젯에서 잠깐 미리 보여준다.
    func setNight(_ n: Night) {
        if n.brightness != night.brightness { nightPreview = Date() + 3 }
        night = n; n.save(); changed()
    }

    func setNotify(_ on: Bool, done: @escaping () -> Void) {
        guard on else { Notify.on = false; return done() }
        Notify.ask { ok in
            Notify.on = ok; done()
            if ok {
                Notify.send("test", ("PixelDesk", tr("Notifications are on. You will hear about limits here.", "알림을 켰습니다. 이제 한도 소식을 여기로 알려드립니다.")))
            } else {
                self.confirm(tr("Notifications are not allowed", "알림이 허용되지 않았습니다"),
                             tr("Allow PixelDesk in System Settings > Notifications, then turn this on again.", "시스템 설정 > 알림에서 PixelDesk를 허용한 뒤 다시 켜 주세요."),
                             tr("Open System Settings", "시스템 설정 열기")) { Notify.openSystemSettings() }
            }
        }
    }

    func setWalker(_ w: Walker) { Walker.selected = w; state.walker = w; changed() }

    // MARK: 계정

    /// 상태 점의 색과 설명
    func status(_ a: Account) -> (text: String, color: Color) {
        let v = state.usage.values[a.id]
        if logins[a] != nil { return (tr("Logging in", "로그인 중"), .yellow) }
        if state.accounts.hidden.contains(a.id) { return (tr("Hidden, not checked", "숨김, 조회하지 않음"), .gray) }
        if v?.missingCLI == true { return (tr("The \(a.kind.command) command was not found", "\(a.kind.command) 명령을 찾지 못함"), .red) }
        if v?.needsLogin == true { return (tr("Login needed", "로그인 필요"), .yellow) }
        if let p = problems[a.id] { return (p, state.usage.failed(a.id) ? .red : .yellow) }
        return v == nil ? (tr("Checking…", "조회 중…"), .gray) : (tr("Connected", "연결됨"), .green)
    }

    func lastUpdated(_ a: Account) -> String? {
        guard let t = state.usage.values[a.id]?.limits.first?.updatedAt else { return nil }
        let f = DateFormatter(); f.dateStyle = Calendar.current.isDateInToday(t) ? .none : .short; f.timeStyle = .short
        f.locale = Locale(identifier: tr("en_US", "ko_KR"))
        return f.string(from: t)
    }

    /// 그릴 수 있는 글자가 없으면 바꾸지 않고 false
    func setAlias(_ a: Account, _ text: String) -> Bool {
        let blank = text.trimmingCharacters(in: .whitespaces).isEmpty, name = Label.drawable(text)
        guard blank || name != nil else { return false }
        state.accounts.aliases[a.id] = name.map { Label.short($0, 16) }
        state.accounts.save(); changed()
        return true
    }

    /// 숨긴 계정은 조회하지 않고, 켜면 바로 조회한다.
    func show(_ a: Account, _ on: Bool) {
        if on { state.accounts.hidden.remove(a.id) } else { state.accounts.hidden.insert(a.id) }
        state.accounts.save()
        if on { state.usage.failures[a.id] = 0; refresh(a) }
        changed()
    }

    /// shared: 터미널에서 쓰는 로그인을 그대로 보여준다. 아니면 PixelDesk에만 따로 로그인한다.
    @discardableResult
    func add(_ k: Account.Kind, shared: Bool) -> Account? {
        guard state.accounts.canAdd(k, shared: shared) else { return nil }
        guard !k.usesKey, k.tool != nil else { missing(k); return nil }
        let a = state.accounts.add(k, shared: shared, taken: Set(AccountList.folders.map(\.lastPathComponent)))
        state.accounts.fresh.insert(a.id)
        if shared {
            // 터미널에 이미 로그인되어 있으면 그대로 쓰고, 아니면 로그인을 시작한다.
            queue(a).async {
                let on = (try? a.login())?.signedIn
                DispatchQueue.main.async {
                    guard self.state.accounts.all.contains(a) else { return }
                    if on == false { self.startLogin(a); self.changed() } else { self.finishLogin(a) }
                }
            }
        } else { startLogin(a) }
        changed()
        return a
    }

    /// API 키로 연결한다. 확인된 키만 저장하므로, 바꾸다가 틀려도 쓰던 키는 남는다.
    @discardableResult
    func connect(_ k: Account.Kind, key: String, to old: Account? = nil) -> Account {
        let a = old ?? state.accounts.add(k, shared: false), key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if old == nil { state.accounts.fresh.insert(a.id) }
        queue(a).async {
            let result = Result { try DeepSeekReader.balance(key) != nil }, ok = (try? result.get()) == true
            let saved = ok && Secret.save(key, a.id)
            DispatchQueue.main.async {
                guard self.state.accounts.all.contains(a) else { return }
                if saved { return self.finishLogin(a) }
                if self.state.accounts.fresh.contains(a.id) { self.removeNow(a, discard: true) }
                var why = ok ? tr("The key could not be saved in the Keychain.", "키를 키체인에 저장하지 못했습니다.") : tr("\(k.title) did not accept this key.", "\(k.title)이(가) 이 키를 받지 않았습니다.")
                if case .failure(let e) = result { why = self.reason(e) }
                self.alert(tr("Check the API key", "API 키를 확인해 주세요"), why)
            }
        }
        changed()
        return a
    }

    func remove(_ a: Account) {
        let title = state.accounts.title(a)
        let text = a.kind.usesKey ? tr("This also deletes the API key from your Keychain.", "키체인에 저장한 API 키도 지웁니다.")
            : a.shared ? tr("Your terminal login stays as it is.", "터미널에서 쓰는 로그인은 그대로 남습니다.")
            : tr("This also logs out the copy PixelDesk keeps. Your terminal login is not affected.",
                 "PixelDesk가 따로 보관한 로그인도 로그아웃합니다. 터미널에서 쓰는 로그인에는 영향이 없습니다.")
        confirm(tr("Remove \(title)?", "\(title)을(를) 제거할까요?"), text, tr("Remove", "제거"), destructive: true) { self.removeNow(a) }
    }

    /// discard: 로그인한 적이 없는 폴더라 휴지통에 남기지 않는다.
    func removeNow(_ a: Account, discard: Bool = false) {
        logins.removeValue(forKey: a)?.terminate()
        state.accounts.remove(a); state.accounts.save()
        problems[a.id] = nil; checked[a.id] = nil
        state.usage.values[a.id] = nil; state.usage.failures[a.id] = nil; state.usage.orgs[a.id] = nil
        saveNames()
        watcher.forget(a.id)
        UserDefaults.standard.set(watcher.saved, forKey: "lastLimits")
        changed()
        guard !a.shared else { return }
        queue(a).async {
            a.logout()
            if discard { try? FileManager.default.removeItem(at: a.dir) }
            else { try? FileManager.default.trashItem(at: a.dir, resultingItemURL: nil) }
        }
    }

    func login(_ a: Account) {
        let title = state.accounts.title(a)
        if let v = state.usage.values[a.id], !v.limits.isEmpty, !v.needsLogin {
            let text = a.shared ? tr("Logging in again also changes the \(title) account you use in the terminal.",
                                     "다시 로그인하면 터미널에서 쓰는 \(title) 계정도 함께 바뀝니다.") : tr("Log in again?", "다시 로그인할까요?")
            confirm(tr("\(title) is already logged in", "\(title)에 이미 로그인되어 있습니다"), text, tr("Log In Again", "다시 로그인")) { self.startLogin(a) }
        } else { startLogin(a) }
    }

    static var loginLimit: TimeInterval = 600

    func startLogin(_ a: Account) {
        guard let tool = a.cli else { return missing(a.kind) }
        logins[a]?.terminate(); expired.remove(a)
        let p = a.loginProcess(tool)
        logins[a] = p
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.logins[a] === p else { return } // 다시 누른 경우 이전 시도는 무시
                self.logins[a] = nil
                if self.expired.remove(a) != nil { self.abandon(a) } else { self.finishLogin(a) }
                self.changed()
            }
        }
        do {
            try p.run()
            // 브라우저를 그냥 닫으면 CLI가 끝없이 기다리므로 정리한다.
            DispatchQueue.main.asyncAfter(deadline: .now() + App.loginLimit) { [weak self, weak p] in
                guard let self, let p, self.logins[a] === p else { return }
                self.cancelLogin(a)
            }
        } catch {
            logins[a] = nil
            if state.accounts.fresh.contains(a.id) { removeNow(a, discard: true) }
            alert(tr("Could not start the login", "로그인을 시작하지 못했습니다"), error.localizedDescription)
        }
    }

    /// 실패 안내 없이 조용히 끝낸다.
    func cancelLogin(_ a: Account) {
        guard let p = logins[a] else { return }
        expired.insert(a)
        _ = stop(p, after: 0)
    }

    /// 로그인을 그만두면 새로 추가하던 계정은 지운다. 그만두기 직전에 로그인이 끝났으면 그대로 쓴다.
    private func abandon(_ a: Account) {
        guard state.accounts.fresh.contains(a.id) else { return refresh(a) }
        queue(a).async {
            let on = (try? a.login())?.signedIn == true
            DispatchQueue.main.async {
                guard self.state.accounts.fresh.contains(a.id), self.logins[a] == nil else { return }
                if on { self.finishLogin(a) } else { self.removeNow(a, discard: true) }
            }
        }
    }

    func finishLogin(_ a: Account) {
        let others = state.accounts.of(a.kind).filter { $0 != a }, name = a.kind.title
        queue(a).async {
            var problem: String?
            let me = try? a.login(), ok = me?.signedIn != false
            if !ok {
                problem = tr("The login did not finish. Please try again.", "로그인이 완료되지 않았습니다. 다시 시도해 주세요.")
            } else if let id = me?.identity, !id.isEmpty, others.contains(where: { (try? $0.login())?.identity == id }) {
                problem = tr("Another \(name) entry already uses this account. To see a different one, switch account or organization in the browser and log in again.",
                             "다른 \(name) 칸과 같은 계정입니다. 다른 계정을 보려면 브라우저에서 계정이나 조직을 바꾼 뒤 다시 로그인해 주세요.")
            }
            DispatchQueue.main.async {
                guard self.state.accounts.all.contains(a) else { return }
                let title = self.state.accounts.title(a)
                if !ok, self.state.accounts.fresh.contains(a.id) { self.removeNow(a, discard: true) }
                self.state.accounts.fresh.remove(a.id)
                        self.syncHooks()
                // 로그인한 계정은 숨겨져 있었더라도 보여준다.
                self.state.usage.values[a.id]?.org = nil // 조직이 바뀌었을 수 있다
                if ok { self.show(a, true) } else if self.state.accounts.all.contains(a) { self.refresh(a) }
                if let problem { self.alert(tr("Check the \(title) login", "\(title) 로그인을 확인해 주세요"), problem) }
            }
        }
    }

    func missing(_ k: Account.Kind) {
        alert(tr("The \(k.command) command was not found", "\(k.command) 명령을 찾지 못했습니다"),
              tr("Install the official CLI first. If it is in an unusual folder, enter that folder under General > CLI folder.", "공식 CLI를 먼저 설치해 주세요. 흔하지 않은 폴더에 설치했다면 일반 > CLI 폴더에 그 폴더를 입력하세요."))
    }

    // MARK: 말풍선

    /// done: 바꿨거나 취소했을 때 부른다.
    func setHooks(_ k: Account.Kind, _ on: Bool, done: @escaping () -> Void) {
        guard on else { applyHooks(k, false); return done() }
        let file = Hooks.file(k), extra = k != .codex ? "" : tr("\n\nCodex asks you to approve new hooks: run codex, type /hooks and approve the ones from PixelDesk.",
                                                               "\n\nCodex는 새 훅을 직접 승인해야 실행합니다. codex를 실행해 /hooks를 입력하고 PixelDesk 훅을 승인하세요.")
        confirm(tr("Show \(k.product) sessions?", "\(k.product) 작업을 보여줄까요?"),
                tr("This adds hooks to \(file). Your other settings are kept, and a backup is saved next to it. Only a session ID, its state and the project folder name are stored on this Mac, never your conversation.",
                   "\(file)에 훅을 추가합니다. 다른 설정은 그대로 두고, 옆에 백업을 만듭니다. 세션 ID, 상태, 프로젝트 폴더 이름만 이 Mac에 저장하고 대화 내용은 저장하지 않습니다.") + extra,
                tr("Turn On", "켜기"), cancelled: done) { self.applyHooks(k, true); done() }
    }

    private func applyHooks(_ k: Account.Kind, _ on: Bool) {
        switch Hooks.apply(on, k, state.accounts.all) {
        case 0: break
        case 3: alert(tr("jq is required", "jq가 필요합니다"), "brew install jq")
        case 2: alert(tr("Settings were not changed", "설정을 바꾸지 못했습니다"),
                      tr("Could not read or write \(Hooks.file(k)).", "\(Hooks.file(k))을 읽거나 쓸 수 없습니다."))
        default: alert(tr("Settings were not changed", "설정을 바꾸지 못했습니다"), "hooks.sh")
        }
    }

    /// 켜 둔 훅을 새 버전에 맞추고, 그 뒤에 추가한 계정에도 넣는다.
    func syncHooks() {
        let accounts = state.accounts.all
        DispatchQueue.global(qos: .utility).async { for k in Hooks.kinds where Hooks.run("status", k) == 0 { _ = Hooks.apply(true, k, accounts) } }
    }

    // MARK: 안내 창

    /// 위젯이 화면을 덮고 있어도 가려지지 않게 항상 설정 창에 붙여서 띄운다.
    private func sheet(_ al: NSAlert, _ then: @escaping (NSApplication.ModalResponse) -> Void) {
        openSettings(nil)
        al.beginSheetModal(for: settings!.window, completionHandler: then)
    }

    func alert(_ title: String, _ text: String) {
        let al = NSAlert(); al.messageText = title; al.informativeText = text
        sheet(al) { _ in }
    }

    func confirm(_ title: String, _ text: String, _ action: String, destructive: Bool = false, cancelled: @escaping () -> Void = {}, then: @escaping () -> Void) {
        let al = NSAlert(); al.messageText = title; al.informativeText = text
        al.addButton(withTitle: action).hasDestructiveAction = destructive
        al.addButton(withTitle: tr("Cancel", "취소"))
        sheet(al) { $0 == .alertFirstButtonReturn ? then() : cancelled() }
    }
}
