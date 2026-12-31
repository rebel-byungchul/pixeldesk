import AppKit
import SwiftUI

// Xcode 없이 빌드되도록 매크로가 필요한 @State 대신 모든 상태를 SettingsModel에 둔다.

/// 설정 창이 보여주는 상태. 값은 App이 갖고 있고, 바뀌면 changed()로 다시 그린다.
final class SettingsModel: ObservableObject {
    unowned let app: App
    @Published var selected: String? { didSet { if selected != oldValue { loadName(); newKey = "" } } }
    @Published private(set) var name = ""
    @Published private(set) var nameRefused = false
    /// 작업 상태를 보여주는 서비스와, Codex에서 아직 승인하지 않았는지
    @Published private(set) var hooks: Set<Account.Kind> = []
    @Published private(set) var codexReview = false
    /// 자동 실행을 등록하지 않고 앱만 켠 경우 nil
    @Published private(set) var autoStart: Bool?
    @Published private(set) var notify = Notify.on
    @Published private(set) var notifyBlocked = false

    func setNotify(_ on: Bool) { app.setNotify(on) { [weak self] in self?.loadNotify() } }
    private func loadNotify() {
        notify = Notify.on
        Notify.blocked { [weak self] in self?.notifyBlocked = $0 }
    }

    func night<T>(_ k: WritableKeyPath<Night, T>) -> Binding<T> {
        Binding(get: { self.app.night[keyPath: k] }, set: { var n = self.app.night; n[keyPath: k] = $0; self.app.setNight(n) })
    }

    /// 시각만 쓰므로 날짜는 아무 날이나 된다. 서머타임이 바뀌는 날을 피한다.
    func nightTime(_ k: WritableKeyPath<Night, Int>) -> Binding<Date> {
        let cal = Calendar.current, day = cal.date(from: DateComponents(year: 2026, month: 1, day: 15))!, m = night(k)
        return Binding(get: { cal.date(byAdding: .minute, value: m.wrappedValue, to: day)! },
                       set: { let d = cal.dateComponents([.hour, .minute], from: $0); m.wrappedValue = d.hour! * 60 + d.minute! })
    }

    /// 계정 추가 창에서 고른 것
    @Published var adding = false
    @Published var newKind = Account.Kind.claude
    @Published var newShared = false
    @Published var newKey = ""
    @Published var cliPath = UserDefaults.standard.string(forKey: "cliPath") ?? "" {
        didSet { UserDefaults.standard.set(cliPath.isEmpty ? nil : cliPath, forKey: "cliPath") }
    }

    init(_ app: App) {
        self.app = app
        selected = app.state.accounts.all.first?.id
        loadName(); reload()
    }

    func reload() { loadHooks(); autoStart = AutoStart.enabled; loadNotify() }

    func changed() {
        if account == nil { selected = app.state.accounts.all.first?.id }
        objectWillChange.send()
    }

    var accounts: [Account] { app.state.accounts.all }
    var account: Account? { accounts.first { $0.id == selected } }

    func startAdding() { choose(newKind); adding = true }

    /// 터미널 계정을 아직 넣지 않았으면 로그인이 필요 없는 그쪽을 먼저 권한다.
    func choose(_ k: Account.Kind) { newKind = k; newKey = ""; newShared = app.state.accounts.canAdd(k, shared: true) }

    func finishAdding() {
        adding = false
        if newKind.usesKey { selected = app.connect(newKind, key: newKey).id; newKey = "" }
        else if let a = app.add(newKind, shared: newShared) { selected = a.id }
    }

    private func loadName() { name = selected.flatMap { app.state.accounts.aliases[$0] } ?? ""; nameRefused = false }

    /// 입력하는 대로 위젯에 반영한다.
    func setName(_ text: String) {
        guard let a = account else { return }
        name = text
        nameRefused = !app.setAlias(a, text)
    }

    func setHooks(_ k: Account.Kind, _ on: Bool) { app.setHooks(k, on) { [weak self] in self?.reload() } }

    private func loadHooks() {
        hooks = Set(Hooks.kinds.filter { Hooks.run("status", $0) == 0 })
        guard hooks.contains(.codex) else { codexReview = false; return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Hooks.codexNeedsReview()
            DispatchQueue.main.async { if self?.codexReview != r { self?.codexReview = r } }
        }
    }
    func setAutoStart(_ on: Bool) { AutoStart.set(on); autoStart = AutoStart.enabled }
}

/// 로그인할 때 자동 실행. install.sh와 같은 LaunchAgent를 켜고 끄며, 내려받은 앱이라 없으면 만든다. 지금 실행 중인 앱에는 영향이 없다.
enum AutoStart {
    static let label = "local.pixeldesk"
    private static let launchctl = URL(fileURLWithPath: "/bin/launchctl")

    static var enabled: Bool? {
        guard let program = program(plist) else { return canInstall(Bundle.main.bundleURL) ? false : nil }
        guard FileManager.default.isExecutableFile(atPath: program) else { return canInstall(Bundle.main.bundleURL) ? false : nil } // 앱을 옮겼거나 지웠다
        guard let d = try? runTool(launchctl, ["print-disabled", "gui/\(getuid())"], timeout: 5) else { return nil }
        return parse(String(decoding: d, as: UTF8.self))
    }

    private static var plist: URL { home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }

    static func program(_ plist: URL) -> String? {
        (NSDictionary(contentsOf: plist)?["ProgramArguments"] as? [String])?.first
    }

    /// 다운로드 폴더나 macOS가 격리한 임시 위치에서 켠 앱은 경로가 사라질 수 있어, 응용 프로그램 폴더에 있을 때만 등록한다.
    static func canInstall(_ app: URL) -> Bool {
        app.pathExtension == "app" && ["/Applications", home.appendingPathComponent("Applications").path].contains(app.deletingLastPathComponent().path)
    }

    static func install(_ app: URL, to plist: URL) {
        let d: [String: Any] = ["Label": label, "ProgramArguments": [app.appendingPathComponent("Contents/MacOS/PixelDesk").path],
                                "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Interactive"]
        try? FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: plist, options: .atomic)
    }

    static func parse(_ text: String) -> Bool {
        !text.split(separator: "\n").contains { $0.contains("\"\(label)\"") && ($0.hasSuffix("disabled") || $0.hasSuffix("true")) }
    }

    static func set(_ on: Bool) {
        let app = Bundle.main.bundleURL
        if on, canInstall(app), !(program(plist).map(FileManager.default.isExecutableFile(atPath:)) ?? false) { install(app, to: plist) }
        _ = exitCode(launchctl, [on ? "enable" : "disable", "gui/\(getuid())/\(label)"], timeout: 5)
    }
}

/// 탭을 바꾸면 창 위쪽은 그대로 두고 높이만 내용에 맞춘다.
private final class Tabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        fit(animated: true)
    }

    func fit(animated: Bool) {
        guard let w = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex),
              let size = tabViewItems[selectedTabViewItemIndex].viewController?.preferredContentSize else { return }
        w.title = tabViewItems[selectedTabViewItemIndex].label
        var f = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        f.origin = NSPoint(x: w.frame.midX - f.width / 2, y: w.frame.maxY - f.height)
        w.setFrame(f, display: true, animate: animated && w.isVisible)
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    enum Tab: Int, CaseIterable { case general, widget, accounts, character, about }

    let model: SettingsModel, window: NSWindow
    private let tabs = Tabs(), onClose: () -> Void

    init(_ app: App, onClose: @escaping () -> Void) {
        self.onClose = onClose
        model = SettingsModel(app)
        tabs.tabStyle = .toolbar
        for t in Tab.allCases {
            let c: NSViewController, title: String, icon: String, height: CGFloat
            switch t {
            case .general: c = NSHostingController(rootView: GeneralTab(m: model)); title = tr("General", "일반"); icon = "gearshape"; height = 600
            case .widget: c = NSHostingController(rootView: WidgetTab(m: model)); title = tr("Widget", "위젯"); icon = "menubar.dock.rectangle"; height = 520
            case .accounts: c = NSHostingController(rootView: AccountsTab(m: model)); title = tr("Accounts", "계정"); icon = "person.2"; height = 460
            case .character: c = NSHostingController(rootView: CharacterTab(m: model)); title = tr("Character", "캐릭터"); icon = "pawprint"; height = 540
            case .about: c = NSHostingController(rootView: AboutTab()); title = tr("About", "정보"); icon = "info.circle"; height = 280
            }
            c.title = title; c.preferredContentSize = NSSize(width: width, height: height)
            let item = NSTabViewItem(viewController: c)
            item.label = title; item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        window = NSWindow(contentViewController: tabs)
        super.init()
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    func show(_ tab: Tab?, avoiding widget: NSWindow) {
        if let tab { tabs.selectedTabViewItemIndex = tab.rawValue }
        model.reload()
        if !window.isVisible {
            tabs.fit(animated: false)
            // 위젯이 화면을 다 덮고 있으면 다른 모니터에, 모니터가 하나뿐이면 위젯보다 앞에 띄운다.
            let covered = Placement.screen != nil && widget.isVisible ? widget.screen : nil
            let screen = NSScreen.screens.first { $0 != covered } ?? NSScreen.screens.first
            window.level = screen == covered && covered != nil ? .statusBar + 1 : .normal
            if let v = screen?.visibleFrame {
                window.setFrameOrigin(NSPoint(x: v.midX - window.frame.width / 2, y: v.midY - window.frame.height / 2 + v.height * 0.1))
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ n: Notification) { model.reload() }
    func windowWillClose(_ n: Notification) { onClose() }
}

private extension NSWindow.Level {
    static func + (l: NSWindow.Level, n: Int) -> NSWindow.Level { NSWindow.Level(rawValue: l.rawValue + n) }
}

// MARK: 화면

private let width: CGFloat = 640

/// 위젯과 같은 도트 그림
struct PixelArt: View {
    let rows: [String], colors: [Character: UInt32], dot: CGFloat

    var body: some View {
        SwiftUI.Canvas { g, _ in
            for (y, r) in rows.enumerated() {
                for (x, ch) in r.enumerated() {
                    guard let c = colors[ch] else { continue }
                    g.fill(Path(CGRect(x: CGFloat(x) * dot, y: CGFloat(y) * dot, width: dot, height: dot)), with: .color(Color(c)))
                }
            }
        }
        .frame(width: CGFloat(rows.first?.count ?? 0) * dot, height: CGFloat(rows.count) * dot)
        .accessibilityHidden(true)
    }
}

extension Color {
    init(_ rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct GeneralTab: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        Form {
            Section {
                if let on = m.autoStart {
                    Toggle(tr("Open at login", "로그인할 때 자동 실행"), isOn: Binding(get: { on }, set: m.setAutoStart))
                } else {
                    Toggle(isOn: .constant(false)) {
                        Text(tr("Open at login", "로그인할 때 자동 실행"))
                        Text(tr("Move PixelDesk to the Applications folder first.", "먼저 PixelDesk를 응용 프로그램 폴더로 옮기세요."))
                    }.disabled(true)
                }
                Picker(tr("Show on", "표시할 곳"), selection: Binding(get: { Placement.screen }, set: { m.app.setScreen($0) })) {
                    Text(tr("Small window", "작은 창")).tag(String?.none)
                    Divider()
                    ForEach(Placement.names, id: \.self) { n in
                        Text(Placement.connected(n) ? n : tr("\(n) (not connected)", "\(n) (연결 안 됨)")).tag(String?.some(n))
                    }
                }
            } footer: {
                Text(tr("On a monitor the widget fills the whole screen. If you unplug it, the widget hides until it is back. Drag the small window to move it.",
                        "모니터를 고르면 화면 전체에 표시합니다. 모니터를 빼면 숨고 다시 꽂으면 돌아옵니다. 작은 창은 끌어서 옮길 수 있습니다."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(tr("Dim at night", "밤에 어둡게"), isOn: m.night(\.on))
                if m.app.night.on {
                    DatePicker(tr("From", "시작"), selection: m.nightTime(\.from), displayedComponents: .hourAndMinute)
                    DatePicker(tr("To", "끝"), selection: m.nightTime(\.to), displayedComponents: .hourAndMinute)
                    Slider(value: m.night(\.brightness), in: 0.1...0.8) { Text(tr("Brightness", "밝기")) }
                }
            }
            Section {
                Toggle(tr("Limit notifications", "한도 알림"), isOn: Binding(get: { m.notify }, set: m.setNotify))
            } footer: {
                if m.notifyBlocked {
                    Button(tr("Blocked in System Settings. Open…", "시스템 설정에서 막혀 있습니다. 열기…")) { Notify.openSystemSettings() }.buttonStyle(.link)
                } else {
                    Text(tr("A macOS notification when a limit passes 80% or 95%, or resets after you used at least half of it.",
                            "한도가 80%, 95%를 넘거나, 절반 넘게 쓴 한도가 초기화되면 macOS 알림을 보냅니다."))
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(tr("Continue conversations in another account (Beta)", "다른 계정에서 대화 이어서 하기 (베타)"), isOn: Binding(get: { Handoff.on }, set: m.app.setHandoff))
            } footer: {
                Text(tr("Adds a menu to the widget's right-click. Pick a recent Claude Code conversation and open a copy of it with another Claude account or in Codex. Nothing moves by itself.",
                        "위젯의 오른쪽 클릭 메뉴에 추가됩니다. 최근 Claude Code 대화를 골라 복사본을 다른 Claude 계정이나 Codex에서 엽니다. 저절로 옮겨지는 일은 없습니다."))
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField(tr("CLI folder", "CLI 폴더"), text: $m.cliPath, prompt: Text(tr("Found automatically", "자동으로 찾기")))
            } footer: {
                Text(tr("Only needed if a CLI (claude, codex and so on) is installed in an unusual folder.",
                        "claude, codex 같은 CLI를 흔하지 않은 폴더에 설치했을 때만 입력하세요."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: width).frame(maxHeight: .infinity)
    }
}

/// 시계와 상태 줄. 위에 지금 화면을 그대로 보여준다.
struct WidgetTab: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        let s = m.app.state
        var preview = s; let _ = preview.layout = .normal // 어떤 모니터든 같은 모양으로 미리 보여준다
        Form {
            Section {
                if let i = Scene.base(preview).image()?.cropping(to: CGRect(x: 0, y: 0, width: Canvas.width, height: 56)) {
                    Image(decorative: i, scale: 1).interpolation(.none).resizable()
                        .frame(width: CGFloat(Canvas.width) * 2, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).frame(maxWidth: .infinity)
                }
            }
            Section {
                Picker(tr("Time", "시간 표시"), selection: Binding(get: { s.twelveHour }, set: m.app.setTwelveHour)) {
                    Text(tr("12-hour", "12시간제")).tag(true)
                    Text(tr("24-hour", "24시간제")).tag(false)
                }
                .pickerStyle(.segmented)
            }
            Section(tr("Computer status", "컴퓨터 상태")) {
                ForEach(0..<StatItem.slots, id: \.self) { i in
                    Picker(tr("Position \(i + 1)", "\(i + 1)번째 칸"), selection: Binding(get: { m.app.state.items[i] }, set: { m.app.setItem($0, at: i) })) {
                        Text(tr("Empty", "비우기")).tag(StatItem?.none)
                        Divider()
                        ForEach(StatItem.allCases, id: \.self) { Text($0.title).tag(StatItem?.some($0)) }
                    }
                }
            }
            Section {
                Toggle(tr("Demo mode", "데모 모드"), isOn: Binding(get: { m.app.demo }, set: m.app.setDemo))
            } footer: {
                Text(tr("For photos and videos. Account names, usage and project names on the widget become samples. Turns off when PixelDesk restarts.",
                        "사진과 영상을 찍을 때 켜세요. 위젯의 계정 이름, 사용량, 프로젝트 이름이 예시로 바뀝니다. PixelDesk를 다시 켜면 꺼집니다."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: width).frame(maxHeight: .infinity)
    }
}

struct AccountsTab: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $m.selected) {
                    ForEach(m.accounts, id: \.id) { a in AccountRow(app: m.app, a: a).tag(a.id) }
                }
                Divider()
                HStack(spacing: 4) {
                    Button { m.startAdding() } label: { Image(systemName: "plus").frame(width: 18, height: 18) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(tr("Add account", "계정 추가"))
                    Button { if let a = m.account { m.app.remove(a) } } label: { Image(systemName: "minus").frame(width: 18, height: 18) }
                        .buttonStyle(.borderless).disabled(m.account == nil)
                        .accessibilityLabel(tr("Remove account", "계정 제거"))
                    Spacer()
                }
                .padding(6)
            }
            .frame(width: 220)
            Divider()
            if let a = m.account { AccountDetail(m: m, a: a) } else {
                Text(tr("Click + to add an account.", "+를 눌러 계정을 추가하세요."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width).frame(maxHeight: .infinity)
        .sheet(isPresented: $m.adding) { AddAccount(m: m) }
    }
}

/// 서비스와 로그인 방식을 고른다. 모든 서비스가 같은 순서를 따르고, 안 되는 것은 이유를 보여준다.
struct AddAccount: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        let k = m.newKind, list = m.app.state.accounts, found = k.tool != nil
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Add Account", "계정 추가")).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                ForEach(Account.Kind.allCases, id: \.self) { s in
                    Button { m.choose(s) } label: {
                        VStack(spacing: 8) {
                            PixelArt(rows: s.logo.rows, colors: s.logoOnWindow, dot: 3).frame(height: 32)
                            Text(s.title).fontWeight(s == k ? .semibold : .regular)
                        }
                        .opacity(s.tool == nil && s != k ? 0.4 : 1) // 설치되지 않은 CLI
                        .frame(maxWidth: .infinity).padding(.vertical, 10).modifier(Card(on: s == k))
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(s == k ? .isSelected : [])
                }
            }
            if k.usesKey { key(k) } else {
            option(true, tr("Use my terminal account", "터미널에서 쓰는 계정"),
                   list.canAdd(k, shared: true) ? tr("Shows the account the \(k.command) command is logged in to.", "\(k.command) 명령에 로그인된 계정을 그대로 보여줍니다.")
                       : tr("Already added.", "이미 추가했습니다."))
            option(false, tr("Log in to another account", "다른 계정으로 로그인"),
                   list.canAdd(k, shared: false) ? tr("Kept only in PixelDesk. Your terminal account does not change.", "PixelDesk에만 보관합니다. 터미널 계정은 바뀌지 않습니다.")
                       : tr("Not available: \(k.command) can keep only one login.", "지원하지 않음: \(k.command)는 로그인을 하나만 저장할 수 있습니다."))
            }
            if !found {
                Text(tr("The \(k.command) command was not found. Install the official CLI first, or enter its folder under General > CLI folder.",
                        "\(k.command) 명령을 찾지 못했습니다. 공식 CLI를 먼저 설치하거나 일반 > CLI 폴더에 설치한 폴더를 입력하세요."))
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(tr("Cancel", "취소")) { m.adding = false }.keyboardShortcut(.cancelAction)
                Button(m.newShared || k.usesKey ? tr("Add", "추가") : tr("Log In…", "로그인…")) { m.finishAdding() }
                    .keyboardShortcut(.defaultAction).disabled(!found || !list.canAdd(k, shared: m.newShared) || k.usesKey && m.newKey.isEmpty)
            }
        }
        .padding(20).frame(width: 540)
    }

    private func key(_ k: Account.Kind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField(tr("API key", "API 키"), text: $m.newKey, prompt: Text("sk-…")).textFieldStyle(.roundedBorder)
            Text(tr("\(k.title) has no CLI, so PixelDesk asks its official API for your balance. The key is stored in your macOS Keychain and sent only to api.deepseek.com.",
                    "\(k.title)은(는) CLI가 없어 공식 API로 잔액을 조회합니다. 키는 macOS 키체인에 저장하고 api.deepseek.com에만 보냅니다."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(_ shared: Bool, _ title: String, _ text: String) -> some View {
        let can = m.app.state.accounts.canAdd(m.newKind, shared: shared), on = can && m.newShared == shared
        return Button { m.newShared = shared } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10).modifier(Card(on: on))
        }
        .buttonStyle(.plain).disabled(!can).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Card: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
    }
}

struct AccountRow: View {
    let app: App, a: Account

    var body: some View {
        let status = app.status(a)
        HStack(spacing: 9) {
            PixelArt(rows: a.logo.rows, colors: a.kind.logoOnWindow, dot: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.state.accounts.title(a)).lineLimit(1)
                Text(caption)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Circle().fill(status.color).frame(width: 8, height: 8).accessibilityLabel(status.text)
        }
        .padding(.vertical, 3)
    }

    /// 팀인지 알려주지 않는 서비스를 개인 계정이라고 쓰지 않는다.
    private var caption: String {
        let org = app.state.usage.orgs[a.id] ?? (a.kind.knowsOrg ? tr("Personal", "개인 계정") : nil)
        return [org, a.shared ? tr("Terminal", "터미널") : a.kind.usesKey ? tr("API key", "API 키") : org == nil ? tr("Separate login", "별도 로그인") : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

struct AccountDetail: View {
    @ObservedObject var m: SettingsModel
    let a: Account

    var body: some View {
        let app = m.app, v = app.state.usage.values[a.id], status = app.status(a)
        Form {
            Section {
                LabeledContent(tr("Status", "상태")) {
                    HStack(spacing: 6) { Circle().fill(status.color).frame(width: 8, height: 8); Text(status.text) }
                }
                if let o = app.state.usage.orgs[a.id] { LabeledContent(tr("Organization", "조직"), value: o) }
                ForEach(usage(v), id: \.0) { LabeledContent($0.0, value: $0.1) }
                if let t = app.lastUpdated(a) { LabeledContent(tr("Last updated", "마지막 갱신"), value: t) }
            }
            Section {
                Toggle(tr("Show on widget", "위젯에 표시"), isOn: Binding(get: { !app.state.accounts.hidden.contains(a.id) }, set: { app.show(a, $0) }))
                TextField(tr("Name", "이름"), text: Binding(get: { m.name }, set: m.setName), prompt: Text(tr("Automatic", "자동")))
            } footer: {
                Text(m.nameRefused ? tr("The pixel font only has English letters and numbers.", "픽셀 글꼴에는 영문과 숫자만 있습니다.")
                     : tr("English letters and numbers. About 6 or 7 characters fit.", "영문과 숫자로 6~7자 정도가 들어갑니다."))
                    .foregroundStyle(m.nameRefused ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Section {
                if a.kind.usesKey {
                    HStack {
                        SecureField(tr("New API key", "새 API 키"), text: $m.newKey, prompt: Text("sk-…"))
                        Button(tr("Change", "바꾸기")) { app.connect(a.kind, key: m.newKey, to: a); m.newKey = "" }.disabled(m.newKey.isEmpty)
                    }
                } else if app.logins[a] != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(a.kind.loginInTerminal ? tr("Finish the login in the Terminal window…", "터미널 창에서 로그인을 마쳐 주세요…") : tr("Finish the login in your browser…", "브라우저에서 로그인을 마쳐 주세요…")).foregroundStyle(.secondary)
                        Spacer()
                        Button(tr("Cancel", "취소")) { app.cancelLogin(a) }
                    }
                } else {
                    LabeledContent(a.shared ? tr("Shared with your terminal", "터미널과 같은 로그인") : tr("Separate from your terminal", "터미널과 별개인 로그인")) {
                        Button(v?.limits.isEmpty == false ? tr("Log In Again…", "다시 로그인…") : tr("Log In…", "로그인…")) { app.login(a) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func usage(_ v: AccountUsage?) -> [(String, String)] {
        [(tr("5 hours", "5시간 한도"), v?.fiveHour), (tr("Week", "주간 한도"), v?.week), ("Fable", v?.fable)].compactMap { name, l in
            l.map { l in
                if let m = l.amount { return (a.kind == .deepseek ? tr("Balance", "잔액") : tr("Spent this month", "이번 달 사용액"), m) }
                let named = l.window == "MONTH" ? tr("Month", "월간 한도") : !l.window.isEmpty && l.window != "WEEK" ? tr("Limit (\(l.window))", "한도 (\(l.window))") : name
                return (named, tr("\(Int(l.percent.rounded()))% used", "\(Int(l.percent.rounded()))% 사용"))
            }
        }
    }
}

struct CharacterTab: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        Form {
            Section(tr("Character", "캐릭터")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 14) {
                    ForEach(Walker.allCases, id: \.self) { w in
                        let on = m.app.state.walker == w
                        Button { m.app.setWalker(w) } label: {
                            VStack(spacing: 6) {
                                PixelArt(rows: w.frame(0), colors: w.colors, dot: 5)
                                    .frame(maxWidth: .infinity).frame(height: 74)
                                    .background(Color(Palette.bg), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 3))
                                Text(w.title).fontWeight(on ? .semibold : .regular)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(Hooks.kinds, id: \.self) { k in
                    Toggle(isOn: Binding(get: { m.hooks.contains(k) }, set: { m.setHooks(k, $0) })) {
                        Text(k.product)
                        if k == .codex, m.codexReview {
                            Text(tr("Waiting for your approval: run codex, type /hooks and approve PixelDesk.", "승인 필요: codex를 실행해 /hooks를 입력하고 PixelDesk 훅을 승인하세요.")).foregroundStyle(.orange)
                        } else if k == .agy {
                            Text(tr("Working and done only. agy does not report when it waits for you.", "작업 중과 완료만 나옵니다. agy는 승인 대기를 알려주지 않습니다."))
                        }
                    }
                    .disabled(k.tool == nil && !m.hooks.contains(k))
                }
            } header: {
                Text(tr("Show sessions", "작업 상태 표시"))
            } footer: {
                Text(tr("The character tells you when a session waits for you or has finished. With two or more sessions, each gets its own. Adds hooks to the CLI's settings file and keeps everything else in it.",
                        "작업이 답을 기다리거나 끝나면 캐릭터가 알려줍니다. 작업이 둘 이상이면 작업마다 하나씩 나옵니다. CLI 설정 파일에 훅을 추가하며 다른 설정은 그대로 둡니다."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: width).frame(maxHeight: .infinity)
    }
}

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("PixelDesk").font(.title2.bold())
            Text(tr("Version \(version)", "버전 \(version)")).foregroundStyle(.secondary)
            Link("GitHub", destination: URL(string: "https://github.com/rebel-byungchul/pixeldesk")!)
            Text(tr("MIT License. An unofficial project, not affiliated with the services it shows.",
                    "MIT 라이선스. 표시하는 서비스들과 관계없는 비공식 프로젝트입니다."))
                .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
        .frame(width: width).frame(maxHeight: .infinity)
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }
}
