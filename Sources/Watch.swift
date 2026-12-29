import Foundation

/// 한도가 80%, 95%를 넘는 순간과, 많이 쓴 한도가 초기화되는 순간을 찾는다.
struct LimitWatcher {
    enum Event { case crossed, reset }
    private var last: [String: Limit] = [:]

    mutating func update(_ id: String, _ limit: Limit?) -> Event? {
        guard let l = limit else { return nil }
        let old = last[id]
        last[id] = l
        if let old, old.percent >= 50, l.percent < old.percent,
           let a = old.resetsAt, l.resetsAt.map({ $0 > a.addingTimeInterval(3600) }) ?? true { return .reset }
        let before = old?.percent ?? 0
        return [80.0, 95.0].contains { before < $0 && l.percent >= $0 } ? .crossed : nil
    }
}

/// hook.sh가 남긴 Claude Code 세션 상태를 센다.
struct SessionStatus: Equatable {
    var waiting = 0, done = 0, working = 0

    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/PixelDesk/sessions")

    /// 비정상 종료된 세션이 남지 않도록 오래된 상태는 무시한다. dismissed 이전의 완료 표시는 숨긴다.
    static func read(now: Date = Date(), dismissed: Date = .distantPast, dir: URL = dir) -> SessionStatus {
        var s = SessionStatus()
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        for f in files {
            guard let at = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let state = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let age = now.timeIntervalSince(at)
            if age > 86400 { try? FileManager.default.removeItem(at: f); continue }
            switch state {
            case "waiting" where age < 7200: s.waiting += 1
            case "done" where age < 600 && at > dismissed: s.done += 1
            case "working" where age < 1800: s.working += 1
            default: break
            }
        }
        return s
    }
}
