import Foundation

enum Palette {
    static let bg: UInt32 = 0x12121F, panel: UInt32 = 0x3B3F5C, dim: UInt32 = 0x8085A8, slot: UInt32 = 0x262A40
    static let text: UInt32 = 0xF6F0D8, green: UInt32 = 0x7BD66F, yellow: UInt32 = 0xF2C14E, red: UInt32 = 0xEF5D60
    static let blue: UInt32 = 0x6EC6FF, orange: UInt32 = 0xE08A5F
    static let account1: UInt32 = 0xC3E85A, account2: UInt32 = 0xF59BBB
}

struct SceneState {
    var now = Date(), stats = SystemStats(), usage = Usage()
    var walker = Walker.selected, walkerX = 40.0, stride = 0.0, mood = Mood()
    var step: Int { Int(stride) }
    /// 화면 밖에 걸쳐 있으면 안으로 들어온 뒤에 잠든다.
    var asleep: Bool { mood.kind == .sleep && status == SessionStatus() && !celebrating && (8...200).contains(walkerX) }
    var status = SessionStatus()
    /// 위젯에 보여줄 계정
    var shown = Service.shown
    /// 승인 대기나 완료를 알리는 중. 화면 안에 들어온 뒤에 멈춘다.
    var wantsAttention: Bool { status.waiting + status.done > 0 }
    var calling: Bool { wantsAttention && (8...216).contains(walkerX) }
    var celebrateUntil = Date.distantPast
    var celebrating: Bool { now < celebrateUntil }
    /// 깜빡이는 칸과 끝나는 시각
    var blink: [String: Date] = [:]
}

enum Scene {
    static func render(_ s: SceneState) -> Canvas {
        var c = Canvas(background: Palette.bg)
        clock(&c, s.now)
        walker(&c, s)
        system(&c, s.stats)
        ai(&c, s)
        return c
    }

    private static func clock(_ c: inout Canvas, _ now: Date) {
        let d = Calendar(identifier: .gregorian).dateComponents([.month, .day, .weekday, .hour, .minute, .second], from: now)
        let colon = d.second! % 2 == 0 ? ":" : " "
        c.text(String(format: "%02d%@%02d", d.hour!, colon, d.minute!), 9, 5, Palette.text, scale: 5)
        let day = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"][d.weekday! - 1]
        let dayColor = d.weekday == 1 ? Palette.red : d.weekday == 7 ? Palette.blue : Palette.yellow
        c.textRight(day, 231, 6, dayColor, scale: 2)
        c.textRight(String(format: "%02d/%02d", d.month!, d.day!), 231, 25, Palette.text, scale: 2)
    }

    private static func walker(_ c: inout Canvas, _ s: SceneState) {
        c.rect(6, 65, 228, 1, Palette.panel)
        for x in stride(from: 14, to: 232, by: 23) { c.rect(x, 67, 3, 1, Palette.panel) }
        let x = Int(s.walkerX), running = s.mood.kind == .run && !s.calling
        let hop = running || s.celebrating || (s.calling && s.walker == .cat)
        let y = hop && s.step % 2 == 1 ? 54 : 55
        if s.celebrating { confetti(&c, s.now) }
        c.sprite(s.calling ? s.walker.calling(s.step) : s.walker.frame(s.step, asleep: s.asleep), x, y, ["#": s.walker.color])
        if s.calling {
            let waiting = s.status.waiting > 0, n = waiting ? s.status.waiting : s.status.done
            bubble(&c, x, (waiting ? "OK?" : "DONE!") + (n > 1 ? " \(n)" : ""), waiting ? Palette.yellow : Palette.green)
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

    private static func bubble(_ c: inout Canvas, _ x: Int, _ text: String, _ color: UInt32) {
        let w = Canvas.textWidth(text) + 6
        let right = x + 20 + w <= 234, bx = right ? x + 20 : x - 4 - w
        c.rect(bx + 1, 52, w - 2, 11, color); c.rect(bx, 53, w, 9, color)
        c.rect(right ? bx - 2 : bx + w, 58, 2, 2, color)
        c.text(text, bx + 3, 54, Palette.bg)
    }

    private static func confetti(_ c: inout Canvas, _ now: Date) {
        let t = now.timeIntervalSinceReferenceDate, colors = [Palette.red, Palette.yellow, Palette.green, Palette.blue, Palette.account2]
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

    private static func system(_ c: inout Canvas, _ s: SystemStats) {
        let y = 44
        for (label, v, x) in [("CPU", s.cpu, 9), ("MEM", s.mem, 71)] {
            let p = min(100, max(0, v * 100))
            c.text(label, x, y, Palette.dim)
            c.textRight("\(Int(p.rounded()))%", x + 46, y, level(p))
        }
        c.text("↓", 133, y, Palette.blue); c.textRight(rate(s.down), 169, y, Palette.text)
        c.text("↑", 195, y, Palette.orange); c.textRight(rate(s.up), 231, y, Palette.text)
    }

    static func remaining(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        if m >= 1440 { return "\(m / 1440)D\(m % 1440 / 60)H" }
        return m >= 60 ? "\(m / 60)H\(m % 60)M" : "\(m)M"
    }

    private static func ai(_ c: inout Canvas, _ s: SceneState) {
        let u = s.usage, labels = Label.make(orgs: u.orgs)
        func name(_ s: Service, _ max: Int) -> String { Label.short(labels[s] ?? s.name, max) }
        c.frame(6, 74, 228, 84, Palette.panel)
        c.rect(12, 74, Canvas.textWidth("AI USED") + 4, 1, Palette.bg)
        c.text("AI USED", 14, 71, Palette.dim)
        let claude = ClaudeAccount.allCases.filter { s.shown.contains(Service(rawValue: $0.rawValue)!) }
        let singles = [Service.codex, .agy].filter(s.shown.contains)
        // Claude가 두 줄이면 나머지는 한 줄에 나란히, 아니면 한 줄씩 넓게 쓴다.
        let paired = claude.count == 2 && singles.count == 2
        let singleRows = paired ? 1 : singles.count, rows = claude.count + singleRows
        guard rows > 0 else {
            let t = "RIGHT CLICK TO ADD"
            c.text(t, (Canvas.width - Canvas.textWidth(t)) / 2, 113, Palette.dim)
            return
        }
        // 남는 세로 공간을 줄 사이에 고르게 나눈다.
        let gap = Double(80 - claude.count * 22 - singleRows * 17) / Double(rows + 1)
        var top = 78 + gap
        for a in claude {
            claudeRow(&c, Int(top), a, name(Service(rawValue: a.rawValue)!, 7), s)
            top += 22 + gap
        }
        for (i, service) in singles.enumerated() {
            single(&c, paired && i == 1 ? 124 : 12, Int(top), width: paired ? 104 : 216, name(service, paired ? 6 : 16), service, s)
            if !paired { top += 17 + gap }
        }
    }

    private static func claudeRow(_ c: inout Canvas, _ y: Int, _ a: ClaudeAccount, _ name: String, _ s: SceneState) {
        let v = s.usage.claude[a], service = Service(rawValue: a.rawValue)!
        c.sprite(Logo.claude.rows, 12, y - 1, Logo.claude.colors)
        c.text(name, 23, y, a == .claude1 ? Palette.account1 : Palette.account2)
        if v?.needsLogin == true { c.text("LOGIN", 23, y + 10, Palette.yellow) }
        else if s.usage.failed(service, hasValue: v != nil) { c.text("ERR", 23, y + 10, Palette.red) }
        cell(&c, 66, y, "5H", cells: 10, v?.fiveHour, "\(a.rawValue).5h", s)
        cell(&c, 112, y, "WEEK", cells: 13, v?.week, "\(a.rawValue).week", s)
        // 초기화 시각이 주간 한도와 같으면 다시 쓰지 않는다.
        let same = v?.fable?.resetsAt.flatMap { f in v?.week?.resetsAt.map { abs($0.timeIntervalSince(f)) < 3600 } } ?? false
        cell(&c, 170, y, "FABLE", cells: 15, v?.fable, "\(a.rawValue).fable", s, showReset: !same)
    }

    /// 화면에 쓸 값. 초기화 시각이 지난 값은 더 이상 맞지 않으므로 숫자 대신 RESET으로 표시한다.
    private struct Reading {
        var percent = "--", value = 0.0, note = "", color = Palette.dim, textColor = Palette.dim, hidden = false

        init(_ limit: Limit?, _ id: String, _ s: SceneState) {
            guard let l = limit else { return }
            if let r = l.resetsAt, r <= s.now { note = "RESET"; return }
            let stale = s.now.timeIntervalSince(l.updatedAt) > 900
            percent = "\(Int(l.percent.rounded()))%"; value = l.percent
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

    private static func single(_ c: inout Canvas, _ x: Int, _ y: Int, width: Int, _ name: String, _ service: Service, _ s: SceneState) {
        let codex = service == .codex, u = codex ? s.usage.codex : s.usage.agy, logo = codex ? Logo.openAI : .antigravity
        let window = codex ? "WEEK" : u.limit?.window ?? "WEEK"
        let r = Reading(u.limit, service.rawValue, s), right = x + width - 1
        c.sprite(logo.rows, x, y - 1, logo.colors)
        c.text(name, x + 11, y, codex ? Palette.text : Palette.blue)
        c.text(window, x + 11 + (name.count + 1) * 6, y, Palette.dim)
        if !r.hidden { c.textRight(r.percent, right, y, r.textColor) }
        bar(&c, x, y + 10, cells: (width - 44) / 4, r.hidden ? 0 : r.value, r.color)
        if u.needsLogin { c.textRight("LOGIN", right, y + 9, Palette.yellow) }
        else if s.usage.failed(service, hasValue: u.limit != nil) { c.textRight("ERR", right, y + 9, Palette.red) }
        else { c.textRight(r.note, right, y + 9, Palette.dim) }
    }
}
