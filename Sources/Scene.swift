import Foundation

enum Palette {
    static let bg: UInt32 = 0x12121F, panel: UInt32 = 0x3B3F5C, dim: UInt32 = 0x8085A8, slot: UInt32 = 0x262A40
    static let text: UInt32 = 0xF6F0D8, green: UInt32 = 0x7BD66F, yellow: UInt32 = 0xF2C14E, red: UInt32 = 0xEF5D60
    static let blue: UInt32 = 0x6EC6FF, orange: UInt32 = 0xE08A5F
    /// Claude 계정 이름 색
    static let accounts: [UInt32] = [0xC3E85A, 0xF59BBB, 0x8FD3FF, 0xF2C14E, 0xC7A6FF]
}

struct SceneState {
    var layout = Layout.normal
    var now = Date(), stats = SystemStats(), usage = Usage()
    var walker = Walker.selected, walkerX = 40.0, stride = 0.0, mood = Mood()
    var step: Int { Int(stride) }
    /// 화면 밖에 걸쳐 있으면 안으로 들어온 뒤에 잠든다.
    var asleep: Bool { mood.kind == .sleep && status == SessionStatus() && !celebrating && (8...Double(layout.width - 40)).contains(walkerX) }
    var status = SessionStatus()
    /// 작업이 둘 이상일 때 나오는 캐릭터들과 지금 있는 자리, 걸어온 거리
    var crew: [Session] { status.crew.count > 1 ? status.crew : [] }
    var actors: [String: Crew.Actor] = [:], pace = 0.0
    var accounts = AccountList()
    var items = StatItem.chosen, twelveHour = UserDefaults.standard.bool(forKey: "twelveHour")
    /// 승인 대기나 완료를 알리는 중. 화면 안에 들어온 뒤에 멈춘다.
    var wantsAttention: Bool { status.waiting + status.done > 0 }
    var calling: Bool { wantsAttention && (8...Double(layout.width - 24)).contains(walkerX) }
    var celebrateUntil = Date.distantPast
    var celebrating: Bool { now < celebrateUntil }
    /// 깜빡이는 칸과 끝나는 시각
    var blink: [String: Date] = [:]
    var blinking: Bool { blink.values.contains { now < $0 } }
}

enum Scene {
    /// 캐릭터, 말풍선, 색종이가 움직이는 줄. 이 띠만 초당 8번 그리고 나머지는 내용이 바뀔 때만 그린다.
    static let stage = 51..<65 // 그릴 때 쓰는 줄 번호. 화면에서의 위치는 Layout이 정한다.

    static func render(_ s: SceneState) -> Canvas {
        var c = base(s)
        c.paste(walker(s), at: s.layout.stage)
        return c
    }

    /// 띠를 뺀 나머지. 바뀌는 조건은 BaseKey에 모두 들어 있어야 한다.
    static func base(_ s: SceneState) -> Canvas {
        let l = s.layout
        var c = Canvas(background: Palette.bg, width: l.width, rows: 0..<l.height)
        clock(&c, s.now, twelveHour: s.twelveHour, l)
        c.rect(6, l.stage + 14, l.width - 12, 1, Palette.panel)
        for x in stride(from: 14, to: l.width - 8, by: 23) { c.rect(x, l.stage + 16, 3, 1, Palette.panel) }
        system(&c, s.stats, s.items.compactMap { $0 }, l)
        ai(&c, s)
        return c
    }

    struct BaseKey: Equatable {
        var second: Int, half: Int, stats: SystemStats, usage: Usage, accounts: AccountList, blink: [String: Date]
        var items: [StatItem?], twelveHour: Bool, layout: Layout

        init(_ s: SceneState) {
            let t = s.now.timeIntervalSinceReferenceDate
            second = Int(t); half = s.blinking ? Int(t * 2) : 0
            stats = s.stats; usage = s.usage; accounts = s.accounts; blink = s.blink
            items = s.items; twelveHour = s.twelveHour; layout = s.layout
        }
    }

    private static func clock(_ c: inout Canvas, _ now: Date, twelveHour: Bool, _ l: Layout) {
        let d = Calendar(identifier: .gregorian).dateComponents([.month, .day, .weekday, .hour, .minute, .second], from: now)
        let k = l.clockScale, y = l.kind == .wide ? 8 : 5, blink = d.second! % 2 == 0 ? Palette.text : Palette.panel
        // 12시간제에서 자리가 바뀌지 않도록 한 자리 시각은 앞을 비운다.
        let hour = twelveHour ? String(format: "%2d", (d.hour! + 11) % 12 + 1) : String(format: "%02d", d.hour!), minute = String(format: "%02d", d.minute!)
        let half = twelveHour ? d.hour! < 12 ? "AM" : "PM" : nil
        let day = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"][d.weekday! - 1], date = String(format: "%02d/%02d", d.month!, d.day!)
        let dayColor = d.weekday == 1 ? Palette.red : d.weekday == 7 ? Palette.blue : Palette.yellow
        // 쌍점은 1초마다 밝아졌다 흐려진다.
        if l.stackedClock {
            let x = (l.width - 11 * k) / 2
            c.text(hour, x, 8, Palette.text, scale: k)
            c.text(minute, x, 8 + k * 8, Palette.text, scale: k)
            for i in [-1, 1] { c.rect(l.width / 2 + i * 6 - 2, 8 + k * 7 + (k - 4) / 2, 4, 4, blink) }
        } else {
            let x = l.kind == .tall ? (l.width - 29 * k) / 2 : 9
            c.text(hour, x, y, Palette.text, scale: k); c.text(":", x + 12 * k, y, blink, scale: k); c.text(minute, x + 18 * k, y, Palette.text, scale: k)
        }
        switch l.kind {
        case .standard:
            if let half { c.text(half, 163, 6, Palette.dim, scale: 2) }
            c.textRight(day, l.width - 9, 6, dayColor, scale: 2)
            c.textRight(date, l.width - 9, 25, Palette.text, scale: 2)
        case .wide:
            c.textRight(day, 189, 8, dayColor, scale: 2)
            c.textRight(date, 189, 25, Palette.text, scale: 2)
            if let half { c.text(half, 131, 9, Palette.dim) }
        case .tall:
            let y = l.clockHeight + 7
            c.text(day, 9, y, dayColor, scale: 2)
            c.textRight(date, l.width - 9, y, Palette.text, scale: 2)
            if let half { c.text(half, 49, y + 7, Palette.dim) }
        }
    }

    static func walker(_ s: SceneState) -> Canvas {
        var c = Canvas(background: Palette.bg, width: s.layout.width, rows: stage)
        drawWalker(&c, s)
        return c
    }

    private static func drawWalker(_ c: inout Canvas, _ s: SceneState) {
        if !s.crew.isEmpty {
            if s.celebrating { confetti(&c, s.now) }
            Crew.draw(&c, s)
            return
        }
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
        let right = x + 20 + w <= c.width - 6, bx = right ? x + 20 : x - 4 - w
        c.rect(bx + 1, 52, w - 2, 11, color); c.rect(bx, 53, w, 9, color)
        c.rect(right ? bx - 2 : bx + w, 58, 2, 2, color)
        c.text(text, bx + 3, 54, Palette.bg)
    }

    private static func confetti(_ c: inout Canvas, _ now: Date) {
        let t = now.timeIntervalSinceReferenceDate, colors = [Palette.red, Palette.yellow, Palette.green, Palette.blue, Palette.accounts[1]]
        for i in 0..<(c.width * 3 / 20) {
            let fall = (t * Double(5 + i % 4) + Double(i * 7)).truncatingRemainder(dividingBy: 13)
            c.rect(8 + (i * 53) % (c.width - 16), 52 + Int(fall), 1 + i % 2, 1, colors[i % colors.count])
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

    /// 고른 항목을 같은 간격으로 놓는다. 가로형은 두 줄, 세로형은 한 줄에 하나씩.
    private static func system(_ c: inout Canvas, _ s: SystemStats, _ items: [StatItem], _ l: Layout) {
        func item(_ i: StatItem, _ x: Int, _ y: Int, _ w: Int) {
            let r = i.reading(s)
            c.text(r.label, x, y, r.labelColor); c.textRight(r.value, x + w, y, r.color)
        }
        switch l.kind {
        case .standard:
            let gap = items.count > 1 ? Double(l.width - 18 - items.map(\.width).reduce(0, +)) / Double(items.count - 1) : 0
            var x = 9.0
            for i in items { item(i, Int(x.rounded()), l.stage - 7, i.width); x += Double(i.width) + gap }
        case .wide:
            // 시계와 캐릭터 사이를 고르게 나눈다.
            let gap = min(16, (l.stage - 50) / 3)
            for (n, i) in items.enumerated() { item(i, 9 + n % 2 * 98, 36 + gap + n / 2 * (7 + gap), 82) }
        case .tall:
            for (n, i) in items.enumerated() { item(i, 9, l.clockHeight + 32 + n * 13, l.width - 18) }
        }
    }

    static func remaining(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        if m >= 1440 { return "\(m / 1440)D\(m % 1440 / 60)H" }
        return m >= 60 ? "\(m / 60)H\(m % 60)M" : "\(m)M"
    }

    /// 계정 줄 하나. Claude는 한 줄에 하나, 나머지는 좁으면 둘씩 놓는다.
    struct Row: Equatable {
        var accounts: [Account], tall = false
        var height: Int { accounts[0].kind == .claude ? tall ? 58 : 22 : tall ? 25 : 17 }
    }

    /// 한 화면에 다 들어가지 않으면 여러 쪽으로 나눈다.
    static func pages(_ accounts: [Account], _ l: Layout = .normal) -> [[Row]] {
        let tall = l.kind == .tall, room = l.panel.h - 4
        func fits(_ rows: [Row]) -> Bool { rows.map(\.height).reduce(0, +) + 2 * (rows.count + 1) <= room }
        let claude = accounts.filter { $0.kind == .claude }.map { Row(accounts: [$0], tall: tall) }
        let singles = accounts.filter { $0.kind != .claude }
        let wide = claude + singles.map { Row(accounts: [$0], tall: tall) }
        if fits(wide) { return wide.isEmpty ? [] : [wide] }
        let paired = tall ? singles.map { Row(accounts: [$0], tall: true) }
            : stride(from: 0, to: singles.count, by: 2).map { Row(accounts: Array(singles[$0..<min($0 + 2, singles.count)])) }
        var pages: [[Row]] = [[]]
        for r in claude + paired {
            if fits(pages[pages.count - 1] + [r]) { pages[pages.count - 1].append(r) } else { pages.append([r]) }
        }
        return pages
    }

    private static func ai(_ c: inout Canvas, _ s: SceneState) {
        let shown = s.accounts.shown, l = s.layout, p = l.panel, pages = pages(shown, l), labels = Label.make(orgs: s.usage.orgs)
        let right = p.x + p.w
        c.frame(p.x, p.y, p.w, p.h, Palette.panel)
        c.rect(p.x + 6, p.y, Canvas.textWidth("AI USED") + 4, 1, Palette.bg)
        c.text("AI USED", p.x + 8, p.y - 3, Palette.dim)
        guard !pages.isEmpty else {
            let t = l.kind == .tall ? ["RIGHT CLICK", "TO ADD"] : ["RIGHT CLICK TO ADD"]
            for (i, t) in t.enumerated() { c.text(t, p.x + (p.w - Canvas.textWidth(t)) / 2, p.y + p.h / 2 - 3 + i * 11, Palette.dim) }
            return
        }
        // 8초마다 넘기고, 깜빡이는 한도가 있으면 그 쪽에 머문다.
        let alert = pages.firstIndex { $0.contains { $0.accounts.contains { a in s.blink.contains { $0.key.hasPrefix(a.id + ".") && s.now < $0.value } } } }
        let index = alert ?? Int(s.now.timeIntervalSinceReferenceDate / 8) % pages.count, rows = pages[index]
        if pages.count > 1 {
            let t = "\(index + 1)/\(pages.count)", w = Canvas.textWidth(t)
            c.rect(right - 8 - w, p.y, w + 4, 1, Palette.bg)
            c.textRight(t, right - 7, p.y - 3, Palette.dim)
        }
        // 남는 세로 공간을 줄 사이에 고르게 나눈다.
        let gap = Double(p.h - 4 - rows.map(\.height).reduce(0, +)) / Double(rows.count + 1), x = p.x + 6, w = p.w - 12
        var top = Double(p.y + 4) + gap
        for r in rows {
            for (i, a) in r.accounts.enumerated() {
                let paired = r.accounts.count > 1, column = (w - 8) / 2
                let name = Label.name(a, among: shown, labels, aliases: s.accounts.aliases, max: a.kind == .claude && !r.tall ? 7 : paired ? 6 : 16)
                if a.kind == .claude {
                    let color = Palette.accounts[(s.accounts.of(.claude).firstIndex(of: a) ?? 0) % Palette.accounts.count]
                    if r.tall { claudeTall(&c, x, Int(top), w, a, name, color, s) } else { claudeRow(&c, x, Int(top), w, a, name, color, s) }
                } else if r.tall {
                    singleTall(&c, x, Int(top), w, name, a, s)
                } else {
                    single(&c, i == 0 ? x : x + column + 8, Int(top), width: paired ? column : w, name, a, s)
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

    private static func claudeRow(_ c: inout Canvas, _ x: Int, _ y: Int, _ w: Int, _ a: Account, _ name: String, _ color: UInt32, _ s: SceneState) {
        let v = s.usage.values[a.id]
        c.sprite(Logo.claude.rows, x, y - 1, Logo.claude.colors)
        c.text(name, x + 11, y, color)
        if let (t, color) = problem(a, s) { c.text(t, x + 11, y + 10, color) }
        // 넓은 화면에서는 남는 폭을 세 막대가 나눠 갖는다.
        let more = max(0, (w - 216) / 12), five = 10 + more, week = 13 + more
        let x2 = x + 54 + five * 4 + 6, x3 = x2 + week * 4 + 6, fable = (x + w + 2 - x3) / 4
        cell(&c, x + 54, y, "5H", cells: five, v?.fiveHour, "\(a.id).5h", s)
        cell(&c, x2, y, "WEEK", cells: week, v?.week, "\(a.id).week", s)
        if v?.week != nil, v?.fable == nil { return } // Fable 한도가 없는 요금제
        cell(&c, x3, y, "FABLE", cells: fable, v?.fable, "\(a.id).fable", s, showReset: !sameReset(v))
    }

    /// 초기화 시각이 주간 한도와 같으면 다시 쓰지 않는다.
    private static func sameReset(_ v: AccountUsage?) -> Bool {
        v?.fable?.resetsAt.flatMap { f in v?.week?.resetsAt.map { abs($0.timeIntervalSince(f)) < 3600 } } ?? false
    }

    /// 세로형: 이름 아래에 한도를 한 줄씩 쌓는다.
    private static func claudeTall(_ c: inout Canvas, _ x: Int, _ y: Int, _ w: Int, _ a: Account, _ name: String, _ color: UInt32, _ s: SceneState) {
        let v = s.usage.values[a.id]
        c.sprite(Logo.claude.rows, x, y - 1, Logo.claude.colors)
        c.text(name, x + 11, y, color)
        if let (t, color) = problem(a, s) { c.textRight(t, x + w - 1, y, color) }
        var limits: [(String, Limit?, String)] = [("5H", v?.fiveHour, "5h"), ("WEEK", v?.week, "week")]
        if v?.week == nil || v?.fable != nil { limits.append(("FABLE", v?.fable, "fable")) }
        for (i, (label, l, key)) in limits.enumerated() {
            let r = Reading(l, "\(a.id).\(key)", s), y = y + 12 + i * 16
            c.text(label, x, y, Palette.dim)
            c.text(r.note, x + 38, y, Palette.dim)
            if !r.hidden { c.textRight(r.percent, x + w - 1, y, r.textColor) }
            bar(&c, x, y + 9, cells: (w + 1) / 4, height: 4, r.hidden ? 0 : r.value, r.color)
        }
    }

    private static func singleTall(_ c: inout Canvas, _ x: Int, _ y: Int, _ w: Int, _ name: String, _ a: Account, _ s: SceneState) {
        let main = s.usage.values[a.id]?.main, r = Reading(main?.limit, "\(a.id).\(main?.key ?? "week")", s, stale: a.kind.interval * 5), right = x + w - 1
        c.sprite(a.logo.rows, x, y - 1, a.logo.colors)
        c.text(name, x + 11, y, a.kind.tint)
        if !r.hidden { c.textRight(r.percent, right, y, r.textColor) }
        if main?.limit.amount == nil { bar(&c, x, y + 10, cells: (w + 1) / 4, height: 4, r.hidden ? 0 : r.value, r.color) }
        c.text(period(main), x, y + 17, Palette.dim)
        let (note, color) = problem(a, s) ?? (r.note, Palette.dim)
        c.textRight(note, right, y + 17, color)
    }

    /// 보여주는 한도의 기간 이름
    private static func period(_ m: (limit: Limit, key: String)?) -> String {
        guard let m else { return "" }
        return m.key == "5h" ? "5H" : !m.limit.window.isEmpty ? m.limit.window : m.limit.amount == nil ? "WEEK" : ""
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
        let full = period(main)
        let short = ["WEEK": "WK", "MONTH": "MO"][full] ?? full
        if let t = [full, short].first(where: { Canvas.textWidth($0) <= room }) { c.text(t, at, y, Palette.dim) }
        if !r.hidden { c.textRight(r.percent, right, y, r.textColor) }
        if l?.amount == nil { bar(&c, x, y + 10, cells: (width - 44) / 4, r.hidden ? 0 : r.value, r.color) }
        let (note, color) = problem(a, s) ?? (r.note, Palette.dim)
        c.textRight(note, right, y + 9, color)
    }
}
