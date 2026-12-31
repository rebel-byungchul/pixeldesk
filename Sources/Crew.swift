import Foundation

/// 작업(Claude Code, Codex, agy)이 둘 이상이면 작업마다 캐릭터가 하나씩 나온다. 하나 이하면 Scene.drawWalker가 한 마리를 그린다.
struct Session: Equatable {
    enum State: String { case waiting, done, working }
    var id: String, state: State, name = "", kind = Account.Kind.claude
    /// 자리와 캐릭터 번호. 세션이 끝날 때까지 바뀌지 않는다.
    var seat = 0
}

extension SessionStatus {
    /// 기다린 순서대로 받는다.
    init(_ sessions: [Session]) {
        self.init()
        for s in sessions {
            switch s.state {
            case .waiting: waiting += 1; waitingNames.append(s.name)
            case .done: done += 1; doneNames.append(s.name)
            case .working: working += 1
            }
        }
        crew = sessions.sorted { $0.seat < $1.seat }
    }
}

enum Crew {
    struct Actor: Equatable { var x: Double, left: Bool }
    struct Place { var session: Session, target: Double, left: Bool, tag: String }

    static let nameLength = 8
    private static let cast: [Walker] = [.claude, .cat, .duck, .robot, .dino, .slime, .ghost, .dog]

    /// 첫 자리는 고른 캐릭터, 다음부터는 나머지가 차례로.
    static func walker(_ seat: Int, chosen: Walker) -> Walker { ([chosen] + cast.filter { $0 != chosen })[seat % cast.count] }

    static func tag(_ s: Session, max: Int = nameLength) -> String {
        let name = Label.short(s.name, max)
        switch s.state {
        case .working: return name
        case .waiting: return name.isEmpty ? "OK?" : name + "?"
        case .done: return name.isEmpty ? "DONE!" : name + "!"
        }
    }

    private static func width(_ tag: String, _ state: Session.State) -> Int { tag.isEmpty ? 0 : Canvas.textWidth(tag) + (state == .working ? 3 : 8) }

    /// 캐릭터마다 자리를 나누고, 남는 폭에는 승인 대기, 완료, 작업 중 순서로 이름을 붙인다.
    static func places(_ all: [Session], width: Int, pace: Double) -> [Place] {
        let avail = width - 14, rank: [Session.State: Int] = [.waiting: 0, .done: 1, .working: 2]
        let order = all.indices.sorted { (rank[all[$0].state]!, $0) < (rank[all[$1].state]!, $1) }
        let shown = order.prefix(avail / 20)
        var tags: [Int: String] = [:], used = shown.count * 20
        for i in shown {
            // 불러야 하는 이름은 좁으면 네 글자까지 줄여서라도 넣는다.
            for n in all[i].state == .working ? [nameLength] : [nameLength, 6, 4] {
                let t = tag(all[i], max: n), w = Crew.width(t, all[i].state)
                if w > 0, used + w <= avail { tags[i] = t; used += w; break }
            }
        }
        let room = shown.isEmpty ? 0 : (avail - used) / shown.count, p = Double(min(room, 24))
        var x = 7, result: [Place] = []
        for i in shown.sorted() {
            let s = all[i], t = tags[i] ?? ""
            var dx = 0.0, left = false
            if p > 2 {
                // 제 자리 안에서 왔다 갔다 하고, 부를 때는 가운데에 선다.
                let d = (pace + Double(s.seat) * 17).truncatingRemainder(dividingBy: p * 2)
                if s.state == .working { left = d >= p; dx = left ? p * 2 - d : d } else { dx = p / 2 }
            }
            result.append(Place(session: s, target: Double(x) + dx, left: left, tag: t))
            x += 20 + Crew.width(t, s.state) + room
        }
        return result
    }

    /// 한 프레임만큼 목표 자리로 걸어간다. 새로 온 캐릭터는 화면 왼쪽 밖에서 들어온다.
    static func step(_ actors: [String: Actor], _ places: [Place], speed: Double) -> [String: Actor] {
        var next: [String: Actor] = [:]
        for p in places {
            let a = actors[p.session.id] ?? Actor(x: -16, left: false), d = p.target - a.x, most = max(4, speed * 1.5)
            next[p.session.id] = abs(d) <= most ? Actor(x: p.target, left: p.left) : Actor(x: a.x + (d < 0 ? -most : most), left: d < 0)
        }
        return next
    }

    static func draw(_ c: inout Canvas, _ s: SceneState) {
        let places = places(s.crew, width: c.width, pace: s.pace)
        func actor(_ p: Place) -> Actor { s.actors[p.session.id] ?? Actor(x: p.target, left: p.left) }
        for p in places {
            let a = actor(p), w = walker(p.session.seat, chosen: s.walker), step = s.step + p.session.seat, calls = p.session.state != .working && a.x == p.target
            let rows = calls ? w.calling(step) : w.frame(step)
            c.sprite(a.left && !calls ? rows.map { String($0.reversed()) } : rows, Int(a.x), calls && w != .claude && step % 2 == 0 ? 54 : 55, w.colors)
        }
        for p in places where !p.tag.isEmpty {
            // 걸어가는 동안에는 이름이 겹치지 않게 감춘다. 승인 대기는 늦지 않게 바로 보여준다.
            let a = actor(p), x = Int(a.x) + 18
            guard a.x == p.target || p.session.state == .waiting else { continue }
            if p.session.state == .working { c.text(p.tag, x + 1, 57, p.session.kind.sessionTint); continue }
            let color = p.session.state == .waiting ? Palette.yellow : Palette.green, w = Canvas.textWidth(p.tag) + 5
            c.rect(x + 1, 53, w - 2, 11, color); c.rect(x, 54, w, 9, color); c.rect(x - 1, 58, 1, 2, color)
            c.text(p.tag, x + 3, 55, Palette.bg)
        }
    }
}
