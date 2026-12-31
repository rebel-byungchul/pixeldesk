import Foundation

/// 사진과 영상용 화면. 계정 이름, 사용량, 프로젝트 이름을 모두 예시로 바꾼다.
/// 켜 둔 것을 잊지 않도록 저장하지 않으며, 앱을 다시 켜면 꺼진다.
enum Demo {
    static let names = ["North", "South", "West", "East", "Center"]

    static func usage(_ k: Account.Kind, _ index: Int, _ now: Date) -> AccountUsage {
        func l(_ p: Double, _ t: TimeInterval) -> Limit { Limit(percent: p, resetsAt: now + t, updatedAt: now) }
        switch k {
        case .claude: return index % 2 == 0 ? AccountUsage(fiveHour: l(34, 9_990), week: l(57, 604_700), fable: l(12, 604_700))
            : AccountUsage(fiveHour: l(71, 4_300), week: l(83, 200_000), fable: l(45, 200_000))
        case .codex: return AccountUsage(week: l(81, 90_000))
        case .agy: return AccountUsage(week: l(8, 400_000))
        case .deepseek: return AccountUsage(week: Limit(percent: 0, resetsAt: nil, updatedAt: now, amount: "$12.34"))
        case .cursor, .copilot: var m = l(k == .cursor ? 46 : 72, 1_100_000); m.window = "MONTH"; return AccountUsage(week: m)
        case .minimax, .muse: return AccountUsage(fiveHour: l(64, 7_000), week: l(31, 300_000))
        default: return AccountUsage(week: l(k == .grok ? 28 : 53, 250_000))
        }
    }

    static func orgs(_ accounts: [Account]) -> [String: String] {
        var o: [String: String] = [:]
        for (i, a) in accounts.enumerated() where [.claude, .codex].contains(a.kind) { o[a.id] = "Acme-" + names[i % names.count] }
        return o
    }

    static func crew(_ states: Session.State...) -> SessionStatus {
        let names = ["WEB-APP", "SERVER", "DOCS", "MOBILE", "INFRA", "BLOG", "GAME", "TOOLS"]
        return SessionStatus(states.enumerated().map { Session(id: "demo-\($0)", state: $1, name: names[$0 % names.count], kind: Hooks.kinds[$0 % 3], seat: $0) })
    }

    /// 켜져 있는 계정의 종류와 수, 컴퓨터 상태, 캐릭터는 그대로 쓴다. 계정이 없으면 네 개를 보여준다.
    static func scene(_ real: SceneState) -> SceneState {
        var s = real, list = AccountList()
        var kinds = real.accounts.shown.map(\.kind)
        if kinds.isEmpty { kinds = [.claude, .claude, .codex, .agy] }
        for k in kinds { _ = list.add(k, shared: k != .claude && !k.usesKey && list.of(k).isEmpty) }
        // 남은 시간이 매초 바뀌지 않게 분 단위로 맞춘다.
        let minute = Date(timeIntervalSinceReferenceDate: floor(real.now.timeIntervalSinceReferenceDate / 60) * 60)
        s.accounts = list; s.usage = Usage(); s.blink = [:]; s.status = SessionStatus(); s.celebrateUntil = .distantPast
        s.usage.orgs = orgs(list.all)
        for (i, a) in list.all.enumerated() { s.usage.values[a.id] = usage(a.kind, i, minute) }
        // 20초 동안 작업 중, 승인 대기, 완료, 축하를 한 번씩 보여준다.
        switch Int(real.now.timeIntervalSinceReferenceDate) % 20 {
        case 0..<8: s.status = crew(.working, .working, .working)
        case 8..<12: s.status = crew(.working, .waiting, .working)
        case 12..<16: s.status = crew(.done, .working, .working)
        default: s.status = crew(.working, .working, .working); s.celebrateUntil = .distantFuture
        }
        return s
    }
}
