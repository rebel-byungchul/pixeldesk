import Foundation

enum Palette {
    static let bg: UInt32 = 0x12121F, panel: UInt32 = 0x3B3F5C, dim: UInt32 = 0x8085A8, slot: UInt32 = 0x262A40
    static let text: UInt32 = 0xF6F0D8, green: UInt32 = 0x7BD66F, yellow: UInt32 = 0xF2C14E, red: UInt32 = 0xEF5D60
    static let blue: UInt32 = 0x6EC6FF, orange: UInt32 = 0xE08A5F
    /// Claude 계정 이름 색
    static let accounts: [UInt32] = [0xC3E85A, 0xF59BBB, 0x8FD3FF, 0xF2C14E, 0xC7A6FF]
}

struct SceneState {
    var now = Date(), stats = SystemStats(), usage = Usage()
    var walker = Walker.selected, walkerX = 40.0, stride = 0.0, mood = Mood()
    var step: Int { Int(stride) }
    /// 화면 밖에 걸쳐 있으면 안으로 들어온 뒤에 잠든다.
    var asleep: Bool { mood.kind == .sleep && status == SessionStatus() && !celebrating && (8...200).contains(walkerX) }
    var status = SessionStatus()
    var accounts = AccountList()
    var items = StatItem.chosen, twelveHour = UserDefaults.standard.bool(forKey: "twelveHour")
    /// 승인 대기나 완료를 알리는 중. 화면 안에 들어온 뒤에 멈춘다.
    var wantsAttention: Bool { status.waiting + status.done > 0 }
    var calling: Bool { wantsAttention && (8...216).contains(walkerX) }
    var celebrateUntil = Date.distantPast
    var celebrating: Bool { now < celebrateUntil }
    /// 깜빡이는 칸과 끝나는 시각
    var blink: [String: Date] = [:]
    var blinking: Bool { blink.values.contains { now < $0 } }
}

enum Scene {
    /// 캐릭터, 말풍선, 색종이가 움직이는 줄. 이 띠만 초당 8번 그리고 나머지는 내용이 바뀔 때만 그린다.
    static let stage = 51..<65

    static func render(_ s: SceneState) -> Canvas {
        var c = base(s)
        c.paste(walker(s))
        return c
    }

    /// 띠를 뺀 나머지. 바뀌는 조건은 BaseKey에 모두 들어 있어야 한다.
    static func base(_ s: SceneState) -> Canvas {
        var c = Canvas(background: Palette.bg)
        clock(&c, s.now, twelveHour: s.twelveHour)
        c.rect(6, 65, 228, 1, Palette.panel)
        for x in stride(from: 14, to: 232, by: 23) { c.rect(x, 67, 3, 1, Palette.panel) }
        system(&c, s.stats, s.items.compactMap { $0 })
        ai(&c, s)
        return c
    }

    struct BaseKey: Equatable {
        var second: Int, half: Int, stats: SystemStats, usage: Usage, accounts: AccountList, blink: [String: Date]
        var items: [StatItem?], twelveHour: Bool

        init(_ s: SceneState) {
            let t = s.now.timeIntervalSinceReferenceDate
            second = Int(t); half = s.blinking ? Int(t * 2) : 0
            stats = s.stats; usage = s.usage; accounts = s.accounts; blink = s.blink
            items = s.items; twelveHour = s.twelveHour
        }
    }

    private static func clock(_ c: inout Canvas, _ now: Date, twelveHour: Bool) {
        let d = Calendar(identifier: .gregorian).dateComponents([.month, .day, .weekday, .hour, .minute, .second], from: now)
        // 쌍점은 1초마다 밝아졌다 흐려진다.
        c.text(":", 69, 5, d.second! % 2 == 0 ? Palette.text : Palette.panel, scale: 5)
        if twelveHour {
            // 자리가 바뀌지 않도록 한 자리 시각은 앞을 비운다.
            c.text(String(format: "%2d %02d", (d.hour! + 11) % 12 + 1, d.minute!), 9, 5, Palette.text, scale: 5)
            c.text(d.hour! < 12 ? "AM" : "PM", 163, 6, Palette.dim, scale: 2)
        } else {
            c.text(String(format: "%02d %02d", d.hour!, d.minute!), 9, 5, Palette.text, scale: 5)
        }
        let day = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"][d.weekday! - 1]
        let dayColor = d.weekday == 1 ? Palette.red : d.weekday == 7 ? Palette.blue : Palette.yellow
        c.textRight(day, 231, 6, dayColor, scale: 2)
        c.textRight(String(format: "%02d/%02d", d.month!, d.day!), 231, 25, Palette.text, scale: 2)
    }

    static func walker(_ s: SceneState) -> Canvas {
        var c = Canvas(background: Palette.bg, rows: stage)
        drawWalker(&c, s)
        return c
    }

    private static func drawWalker(_ c: inout Canvas, _ s: SceneState) {
        let x = Int(s.walkerX), running = s.mood.kind == .run && !s.calling
        let hop = running || s.celebrating || (s.calling && s.walker == .cat)
        let y = hop && s.step % 2 == 1 ? 54 : 55
        if s.celebrating { confetti(&c, s.now) }
        c.sprite(s.calling ? s.walker.calling(s.step) : s.walker.frame(s.step, asleep: s.asleep), x, y, s.walker.colors)
        if s.calling {
            let waiting = s.status.waiting > 0
            bubble(&c, x, bubbleText(s.status, s.now), waiting ? Palette.yellow : Palette.green)
            return
        }
        if s.asleep {
            // Z가 하나씩 떠오른다
            let phase = Int(s.now.timeIntervalSinceReferenceDate) % 3
            let z = ["####", "..#.", ".#..", "####"]
            if phase >= 1 { c.sprite(z, x + 18, 58, ["#": Palette.dim]) }
            if phase >= 2 { c.sprite(z, x + 24, 53, ["#": Palette.text]) }
        } else if running {
            // 땀방울이 뒤로 튄다
            let drops = s.step % 2 == 0 ? [(-3, 56), (-6, 59)] : [(-5, 55), (-3, 60)]
            for (dx, dy) in drops { c.rect(x + dx, dy, 1, 2, Palette.blue) }
        } else if s.status.working > 0 {
            // Claude Code가 작업 중이면 생각하는 점 세 개
            for i in 0...(Int(s.now.timeIntervalSinceReferenceDate * 2) % 3) { c.rect(x + 19 + i * 4, 57, 2, 2, Palette.text) }
        }
    }

    /// 여러 세션이 기다리면 3초마다 프로젝트를 바꿔 보여준다. 캐릭터가 어디 있어도 들어가도록 16자까지만 쓴다.
    static func bubbleText(_ s: SessionStatus, _ now: Date) -> String {
        let waiting = s.waiting > 0, n = waiting ? s.waiting : s.done, names = waiting ? s.waitingNames : s.doneNames
        let head = waiting ? "OK?" : "DONE!"
        guard names.count == n, n > 0, names.contains(where: { !$0.isEmpty }) else { return head + (n > 1 ? " \(n)" : "") }
        let i = Int(now.timeIntervalSinceReferenceDate / 3) % n, tail = n > 1 ? " \(i + 1)/\(n)" : ""
        let name = Label.short(names[i], 16 - head.count - 1 - tail.count)
        return head + (name.isEmpty ? "" : " " + name) + tail
    }

    private static func bubble(_ c: inout Canvas, _ x: Int, _ text: String, _ color: UInt32) {
        let w = Canvas.textWidth(text) + 6
        let right = x + 20 + w <= 234, bx = right ? x + 20 : x - 4 - w
        c.rect(bx + 1, 52, w - 2, 11, color); c.rect(bx, 53, w, 9, color)
        c.rect(right ? bx - 2 : bx + w, 58, 2, 2, color)
        c.text(text, bx + 3, 54, Palette.bg)
    }

    private static func confetti(_ c: inout Canvas, _ now: Date) {
        let t = now.timeIntervalSinceReferenceDate, colors = [Palette.red, Palette.yellow, Palette.green, Palette.blue, Palette.accounts[1]]
        for i in 0..<36 {
            let fall = (t * Double(5 + i % 4) + Double(i * 7)).truncatingRemainder(dividingBy: 13)
            c.rect(8 + (i * 53) % 224, 52 + Int(fall), 1 + i % 2, 1, colors[i % colors.count])
        }
    }

    static func level(_ p: Double) -> UInt32 { p >= 80 ? Palette.red : p >= 50 ? Palette.yellow : Palette.green }

    private static func bar(_ c: inout Canvas, _ x: Int, _ y: Int, cells: Int, height: Int = 5, _ p: Double, _ color: UInt32) {
        let on = p <= 0 ? 0 : min(cells, max(1, Int((p / 100 * Double(cells)).rounded())))
        for i in 0..<cells { c.rect(x + i * 4, y, 3, height, i < on ? color : Palette.slot) }
    }

    static func rate(_ b: Double) -> String {
        if b < 1_000 { return "0K" }
        if b < 999_500 { return String(format: "%.0fK", b / 1e3) }
        return String(format: b < 99.95e6 ? "%.1fM" : "%.0fM", b / 1e6)
    }

    /// 고른 항목을 같은 간격으로 놓는다.
    private static func system(_ c: inout Canvas, _ s: SystemStats, _ items: [StatItem]) {
        let gap = items.count > 1 ? Double(222 - items.map(\.width).reduce(0, +)) / Double(items.count - 1) : 0
        var x = 9.0
        for i in items {
            let r = i.reading(s), left = Int(x.rounded())
            c.text(r.label, left, 44, r.labelColor)
            c.textRight(r.value, left + i.width, 44, r.color)
            x += Double(i.width) + gap
        }
    }

    static func remaining(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        if m >= 1440 { return "\(m / 1440)D\(m % 1440 / 60)H" }
        return m >= 60 ? "\(m / 60)H\(m % 60)M" : "\(m)M"
    }

    /// 계정 줄 하나. Claude는 한 줄에 하나, 나머지는 좁으면 둘씩 놓는다.
    struct Row: Equatable {
        var accounts: [Account]
        var height: Int { accounts[0].kind == .claude ? 22 : 17 }
    }

    /// 한 화면에 다 들어가지 않으면 여러 쪽으로 나눈다.
    static func pages(_ accounts: [Account]) -> [[Row]] {
        func fits(_ rows: [Row]) -> Bool { rows.map(\.height).reduce(0, +) + 2 * (rows.count + 1) <= 80 }
        let claude = accounts.filter { $0.kind == .claude }.map { Row(accounts: [$0]) }
        let singles = accounts.filter { $0.kind != .claude }
        let wide = claude + singles.map { Row(accounts: [$0]) }
        if fits(wide) { return wide.isEmpty ? [] : [wide] }
        let paired = stride(from: 0, to: singles.count, by: 2).map { Row(accounts: Array(singles[$0..<min($0 + 2, singles.count)])) }
        var pages: [[Row]] = [[]]
        for r in claude + paired {
            if fits(pages[pages.count - 1] + [r]) { pages[pages.count - 1].append(r) } else { pages.append([r]) }
        }
        return pages
    }

    private static func ai(_ c: inout Canvas, _ s: SceneState) {
        let shown = s.accounts.shown, pages = pages(shown), labels = Label.make(orgs: s.usage.orgs)
        c.frame(6, 74, 228, 84, Palette.panel)
        c.rect(12, 74, Canvas.textWidth("AI USED") + 4, 1, Palette.bg)
        c.text("AI USED", 14, 71, Palette.dim)
        guard !pages.isEmpty else {
            let t = "RIGHT CLICK TO ADD"
            c.text(t, (Canvas.width - Canvas.textWidth(t)) / 2, 113, Palette.dim)
            return
        }
        // 8초마다 넘기고, 깜빡이는 한도가 있으면 그 쪽에 머문다.
        let alert = pages.firstIndex { $0.contains { $0.accounts.contains { a in s.blink.contains { $0.key.hasPrefix(a.id + ".") && s.now < $0.value } } } }
        let index = alert ?? Int(s.now.timeIntervalSinceReferenceDate / 8) % pages.count, rows = pages[index]
        if pages.count > 1 {
            let t = "\(index + 1)/\(pages.count)", w = Canvas.textWidth(t)
            c.rect(226 - w, 74, w + 4, 1, Palette.bg)
            c.textRight(t, 227, 71, Palette.dim)
        }
        // 남는 세로 공간을 줄 사이에 고르게 나눈다.
        let gap = Double(80 - rows.map(\.height).reduce(0, +)) / Double(rows.count + 1)
        var top = 78 + gap
        for r in rows {
            for (i, a) in r.accounts.enumerated() {
                let paired = r.accounts.count > 1
                let name = Label.name(a, among: shown, labels, aliases: s.accounts.aliases, max: a.kind == .claude ? 7 : paired ? 6 : 16)
                if a.kind == .claude {
                    let n = s.accounts.of(.claude).firstIndex(of: a) ?? 0
                    claudeRow(&c, Int(top), a, name, Palette.accounts[n % Palette.accounts.count], s)
                } else {
                    single(&c, i == 0 ? 12 : 124, Int(top), width: paired ? 104 : 216, name, a, s)
                }
            }
            top += Double(r.height) + gap
        }
    }

    private static func problem(_ a: Account, _ s: SceneState) -> (String, UInt32)? {
        let v = s.usage.values[a.id]
        if v?.missingCLI == true { return ("NO CLI", Palette.red) }
        if v?.needsLogin == true { return ("LOGIN", Palette.yellow) }
        return s.usage.failed(a.id) ? ("ERR", Palette.red) : nil
    }

    private static func claudeRow(_ c: inout Canvas, _ y: Int, _ a: Account, _ name: String, _ color: UInt32, _ s: SceneState) {
        let v = s.usage.values[a.id]
        c.sprite(Logo.claude.rows, 12, y - 1, Logo.claude.colors)
        c.text(name, 23, y, color)
        if let (t, color) = problem(a, s) { c.text(t, 23, y + 10, color) }
        cell(&c, 66, y, "5H", cells: 10, v?.fiveHour, "\(a.id).5h", s)
        cell(&c, 112, y, "WEEK", cells: 13, v?.week, "\(a.id).week", s)
        if v?.week != nil, v?.fable == nil { return } // Fable 한도가 없는 요금제
        // 초기화 시각이 주간 한도와 같으면 다시 쓰지 않는다.
        let same = v?.fable?.resetsAt.flatMap { f in v?.week?.resetsAt.map { abs($0.timeIntervalSince(f)) < 3600 } } ?? false
        cell(&c, 170, y, "FABLE", cells: 15, v?.fable, "\(a.id).fable", s, showReset: !same)
    }

    /// 화면에 쓸 값. 초기화 시각이 지난 값은 더 이상 맞지 않으므로 숫자 대신 RESET으로 표시한다.
    private struct Reading {
        var percent = "--", value = 0.0, note = "", color = Palette.dim, textColor = Palette.dim, hidden = false

        init(_ limit: Limit?, _ id: String, _ s: SceneState, stale age: TimeInterval = 900) {
            guard let l = limit else { return }
            if let r = l.resetsAt, r <= s.now { note = "RESET"; return }
            let stale = s.now.timeIntervalSince(l.updatedAt) > age
            percent = l.amount ?? "\(Int(l.percent.rounded()))%"; value = l.percent
            if !stale { color = level(l.percent); textColor = Palette.text }
            if let r = l.resetsAt { note = remaining(r.timeIntervalSince(s.now)) }
            if let until = s.blink[id], s.now < until {
                hidden = Int(s.now.timeIntervalSinceReferenceDate * 2) % 2 == 1
            }
        }
    }

    private static func cell(_ c: inout Canvas, _ x: Int, _ y: Int, _ label: String, cells: Int, _ limit: Limit?, _ id: String,
                             _ s: SceneState, showReset: Bool = true) {
        let r = Reading(limit, id, s), right = x + cells * 4 - 1
        c.text(label, x, y, Palette.dim)
        if !r.hidden { c.textRight(r.percent, right, y, r.textColor) }
        bar(&c, x, y + 9, cells: cells, height: 4, r.hidden ? 0 : r.value, r.color)
        if showReset { c.textRight(r.note, right, y + 15, Palette.dim) }
    }

    private static func single(_ c: inout Canvas, _ x: Int, _ y: Int, width: Int, _ name: String, _ a: Account, _ s: SceneState) {
        let main = s.usage.values[a.id]?.main, l = main?.limit, right = x + width - 1
        let r = Reading(l, "\(a.id).\(main?.key ?? "week")", s, stale: a.kind.interval * 5)
        c.sprite(a.logo.rows, x, y - 1, a.logo.colors)
        c.text(name, x + 11, y, a.kind.tint)
        // 기간 이름은 숫자와 닿으면 줄여 쓴다.
        let at = x + 11 + (name.count + 1) * 6, room = right - Canvas.textWidth(r.percent) - 3 - at
        let full = l == nil ? "" : main?.key == "5h" ? "5H" : l!.window.isEmpty ? l!.amount == nil ? "WEEK" : "" : l!.window
        let short = ["WEEK": "WK", "MONTH": "MO"][full] ?? full
        if let t = [full, short].first(where: { Canvas.textWidth($0) <= room }) { c.text(t, at, y, Palette.dim) }
        if !r.hidden { c.textRight(r.percent, right, y, r.textColor) }
        if l?.amount == nil { bar(&c, x, y + 10, cells: (width - 44) / 4, r.hidden ? 0 : r.value, r.color) }
        let (note, color) = problem(a, s) ?? (r.note, Palette.dim)
        c.textRight(note, right, y + 9, color)
    }
}
