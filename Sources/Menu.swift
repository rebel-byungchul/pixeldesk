import AppKit

/// 클로저로 동작하는 메뉴 항목
final class Item: NSMenuItem {
    private var run: () -> Void = {}
    convenience init(_ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self; state = on ? .on : .off
    }
    @objc private func fire() {
        run()
        (NSApp.delegate as? App)?.frame() // 쉬는 중에도 바로 반영
    }
}

/// settings.json을 고치는 일은 hooks.sh가 맡는다.
enum Hooks {
    static func run(_ command: String) -> Int32? {
        guard let script = Bundle.main.url(forResource: "hooks", withExtension: "sh") else { return nil }
        return exitCode(script, [command], timeout: 10)
    }
}

extension App: NSMenuDelegate {
    /// 열 때마다 지금 상태로 다시 만든다.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let sub = NSMenu()
            items.forEach(sub.addItem)
            m.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
        }
        for a in state.accounts.all {
            let shown = !state.accounts.hidden.contains(a.id)
            let name = state.accounts.title(a) + (state.usage.orgs[a.id].map { " (\($0))" } ?? "")
            submenu(name, statusLines(a).map { NSMenuItem(title: $0, action: nil, keyEquivalent: "") } + [
                .separator(),
                Item(tr("Show on Widget", "위젯에 표시"), on: shown) { [weak self] in self?.show(a, !shown) },
                Item(tr("Log In…", "로그인…")) { [weak self] in self?.login(a) },
                Item(tr("Rename…", "이름 바꾸기…")) { [weak self] in self?.rename(a) },
                .separator(),
                Item(tr("Remove…", "목록에서 제거…")) { [weak self] in self?.remove(a) },
            ])
            m.items.last?.state = shown ? .on : .off
        }
        submenu(tr("Add Account", "계정 추가"), Account.Kind.allCases.filter(state.accounts.canAdd).map { k in
            Item(k.title) { [weak self] in self?.add(k) }
        })
        m.addItem(.separator())

        var names: [String] = []
        for s in NSScreen.screens where !names.contains(s.localizedName) { names.append(s.localizedName) }
        // 빠져 있어도 고른 모니터는 보여준다.
        if let t = Placement.screen, !names.contains(t) { names.append(t) }
        submenu(tr("Display", "표시할 곳"), [
            Item(tr("Small Window", "작은 창"), on: Placement.screen == nil) { [weak self] in Placement.screen = nil; self?.place() }, .separator(),
        ] + names.map { n in
            Item(n, on: Placement.screen == n) { [weak self] in Placement.screen = n; self?.place() }
        })
        submenu(tr("Character", "캐릭터"), Walker.allCases.map { w in
            Item(w.title, on: w == state.walker) { [weak self] in Walker.selected = w; self?.state.walker = w }
        })
        let hooked = Hooks.run("status") == 0
        m.addItem(Item(tr("Claude Code Speech Bubbles", "Claude Code 말풍선"), on: hooked) { [weak self] in self?.setHooks(!hooked) })
        m.addItem(.separator())
        m.addItem(Item(tr("Refresh Now", "지금 새로고침")) { [weak self] in self?.refreshUsage() })
        m.addItem(withTitle: tr("Quit PixelDesk", "PixelDesk 종료"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    // MARK: 계정

    /// 마지막 성공 시각과, 문제가 있으면 그 이유
    func statusLines(_ a: Account) -> [String] {
        let v = state.usage.values[a.id]
        var lines: [String] = []
        if state.accounts.hidden.contains(a.id) { lines.append(tr("Hidden, not checked", "숨김, 조회하지 않음")) }
        else if v?.missingCLI == true { lines.append(tr("The \(a.kind.rawValue) command was not found", "\(a.kind.rawValue) 명령을 찾지 못함")) }
        else if v?.needsLogin == true { lines.append(tr("Login needed", "로그인 필요")) }
        if let p = problems[a.id] { lines.append("⚠︎ " + p) }
        if let t = v?.limits.first?.updatedAt {
            let f = DateFormatter(); f.dateStyle = Calendar.current.isDateInToday(t) ? .none : .short; f.timeStyle = .short
            f.locale = Locale(identifier: tr("en_US", "ko_KR"))
            lines.append(tr("Last updated \(f.string(from: t))", "마지막 갱신 \(f.string(from: t))"))
        }
        return lines.isEmpty ? [tr("Not checked yet", "아직 조회하지 않음")] : lines
    }

    func rename(_ a: Account) {
        let al = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        al.messageText = tr("Name for \(state.accounts.title(a))", "\(state.accounts.title(a))의 이름")
        al.informativeText = tr("English letters and numbers, about 6 or 7 characters fit. Leave it empty to use the automatic name.",
                                "영문과 숫자로 6~7자 정도가 들어갑니다. 비워 두면 자동 이름을 씁니다.")
        field.stringValue = state.accounts.aliases[a.id] ?? ""
        al.accessoryView = field
        al.addButton(withTitle: tr("Save", "저장")); al.addButton(withTitle: tr("Cancel", "취소"))
        al.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard al.runModal() == .alertFirstButtonReturn else { return }
        if !setAlias(a, field.stringValue) {
            alert(tr("That name cannot be shown", "표시할 수 없는 이름입니다"),
                  tr("The pixel font only has English letters and numbers.", "픽셀 글꼴에는 영문과 숫자만 있습니다."))
        }
    }

    /// 그릴 수 있는 글자가 없으면 바꾸지 않고 false
    func setAlias(_ a: Account, _ text: String) -> Bool {
        let blank = text.trimmingCharacters(in: .whitespaces).isEmpty, name = Label.drawable(text)
        guard blank || name != nil else { return false }
        state.accounts.aliases[a.id] = name.map { Label.short($0, 16) }
        state.accounts.save()
        return true
    }

    /// 숨긴 계정은 조회하지 않고, 켜면 바로 조회한다.
    func show(_ a: Account, _ on: Bool) {
        if on { state.accounts.hidden.remove(a.id) } else { state.accounts.hidden.insert(a.id) }
        state.accounts.save()
        if on { state.usage.failures[a.id] = 0; refresh(a) }
    }

    func add(_ k: Account.Kind) {
        guard CLI.find(k.rawValue) != nil else { return missing(k) }
        let a = state.accounts.add(k, taken: Set(AccountList.folders.map(\.lastPathComponent)))
        state.accounts.save()
        // 터미널 로그인을 공유하는 계정은 이미 로그인되어 있을 수 있다.
        if a.shared { refresh(a) } else { startLogin(a) }
    }

    func remove(_ a: Account) {
        let title = state.accounts.title(a)
        let text = a.shared ? tr("Your terminal login stays as it is.", "터미널에서 쓰는 로그인은 그대로 남습니다.")
            : tr("This also logs out the copy PixelDesk keeps. Your terminal login is not affected.",
                 "PixelDesk가 따로 보관한 로그인도 로그아웃합니다. 터미널에서 쓰는 로그인에는 영향이 없습니다.")
        guard confirm(tr("Remove \(title)?", "\(title)을(를) 제거할까요?"), text, tr("Remove", "제거")) else { return }
        logins.removeValue(forKey: a)?.terminate()
        state.accounts.remove(a); state.accounts.save()
        problems[a.id] = nil
        state.usage.values[a.id] = nil; state.usage.failures[a.id] = nil; state.usage.orgs[a.id] = nil
        saveNames()
        watcher.forget(a.id)
        UserDefaults.standard.set(watcher.saved, forKey: "lastLimits")
        guard !a.shared else { return }
        queue(a).async {
            a.logout()
            try? FileManager.default.trashItem(at: a.dir, resultingItemURL: nil)
        }
    }

    func login(_ a: Account) {
        let title = state.accounts.title(a)
        if let v = state.usage.values[a.id], v.week != nil, !v.needsLogin {
            let text = a.shared ? tr("Logging in again also changes the \(title) account you use in the terminal.",
                                     "다시 로그인하면 터미널에서 쓰는 \(title) 계정도 함께 바뀝니다.") : tr("Log in again?", "다시 로그인할까요?")
            guard confirm(tr("\(title) is already logged in", "\(title)에 이미 로그인되어 있습니다"), text, tr("Log In Again", "다시 로그인")) else { return }
        }
        startLogin(a)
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
                if self.expired.remove(a) != nil { self.refresh(a) } else { self.finishLogin(a) }
            }
        }
        do {
            try p.run()
            // 브라우저를 그냥 닫으면 CLI가 끝없이 기다리므로 정리한다.
            DispatchQueue.main.asyncAfter(deadline: .now() + App.loginLimit) { [weak self, weak p] in
                guard let self, let p, self.logins[a] === p else { return }
                self.expired.insert(a)
                _ = stop(p, after: 0)
            }
        } catch {
            logins[a] = nil
            alert(tr("Could not start the login", "로그인을 시작하지 못했습니다"), error.localizedDescription)
        }
    }

    func finishLogin(_ a: Account) {
        let others = state.accounts.of(.claude).filter { $0 != a }
        queue(a).async {
            var problem: String?, ok = true
            let failed = tr("The login did not finish. Please try again.", "로그인이 완료되지 않았습니다. 다시 시도해 주세요.")
            if a.kind == .claude, let tool = a.cli {
                let me = try? ClaudeReader.status(a, tool)
                if me?.signedIn != true { problem = failed; ok = false }
                else if others.contains(where: { (try? ClaudeReader.status($0, tool))?.identity == me?.identity }) {
                    problem = tr("Another Claude entry already uses this account. To see a different one, switch account or organization in the browser and log in again.",
                                 "다른 Claude 칸과 같은 계정입니다. 다른 계정을 보려면 브라우저에서 계정이나 조직을 바꾼 뒤 다시 로그인해 주세요.")
                }
            } else if a.signedIn() == false { problem = failed; ok = false }
            DispatchQueue.main.async {
                guard self.state.accounts.all.contains(a) else { return }
                // 로그인한 계정은 숨겨져 있었더라도 보여준다.
                self.state.usage.values[a.id]?.org = nil // 조직이 바뀌었을 수 있다
                if ok { self.show(a, true) } else { self.refresh(a) }
                if let problem { self.alert(tr("Check the \(self.state.accounts.title(a)) login", "\(self.state.accounts.title(a)) 로그인을 확인해 주세요"), problem) }
            }
        }
    }

    func missing(_ k: Account.Kind) {
        alert(tr("The \(k.rawValue) command was not found", "\(k.rawValue) 명령을 찾지 못했습니다"),
              tr("Install the official CLI first. If it is in an unusual folder, run:", "공식 CLI를 먼저 설치해 주세요. 다른 폴더에 설치했다면 다음을 실행하세요:")
                + "\ndefaults write local.pixeldesk cliPath \"/path/to/folder\"")
    }

    // MARK: 말풍선

    func setHooks(_ on: Bool) {
        if on {
            guard confirm(tr("Turn on speech bubbles?", "말풍선을 켤까요?"),
                          tr("This adds hooks to ~/.claude/settings.json. Your other settings are kept, and a backup is saved next to it. Only a session ID, its state and the project folder name are stored on this Mac, never your conversation.",
                             "~/.claude/settings.json에 훅을 추가합니다. 다른 설정은 그대로 두고, 옆에 백업을 만듭니다. 세션 ID, 상태, 프로젝트 폴더 이름만 이 Mac에 저장하고 대화 내용은 저장하지 않습니다."),
                          tr("Turn On", "켜기")) else { return }
        }
        switch Hooks.run(on ? "install" : "remove") {
        case 0: break
        case 3: alert(tr("jq is required", "jq가 필요합니다"), "brew install jq")
        case 2: alert(tr("Settings were not changed", "설정을 바꾸지 못했습니다"),
                      tr("Could not read or write ~/.claude/settings.json.", "~/.claude/settings.json을 읽거나 쓸 수 없습니다."))
        default: alert(tr("Settings were not changed", "설정을 바꾸지 못했습니다"), "hooks.sh")
        }
    }

    // MARK: 안내 창

    func alert(_ title: String, _ text: String) {
        let al = NSAlert(); al.messageText = title; al.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        al.runModal()
    }

    func confirm(_ title: String, _ text: String, _ action: String) -> Bool {
        let al = NSAlert(); al.messageText = title; al.informativeText = text
        al.addButton(withTitle: tr("Cancel", "취소")); al.addButton(withTitle: action)
        NSApp.activate(ignoringOtherApps: true)
        return al.runModal() == .alertSecondButtonReturn
    }
}
