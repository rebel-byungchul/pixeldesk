import Foundation

/// 한도가 80%, 95%를 넘는 순간과, 많이 쓴 한도가 초기화되는 순간을 찾는다.
struct LimitWatcher {
    enum Event { case crossed, reset }
    private var last: [String: Limit] = [:]

    /// 앱을 다시 켜도 이미 알린 한도를 또 알리지 않도록 마지막 값을 저장해 둔다.
    init(saved: Data? = nil) { last = saved.flatMap { try? JSONDecoder().decode([String: Limit].self, from: $0) } ?? [:] }
    var saved: Data? { try? JSONEncoder().encode(last) }

    mutating func forget(_ account: String) { last = last.filter { !$0.key.hasPrefix(account + ".") } }

    mutating func update(_ id: String, _ limit: Limit?) -> Event? {
        guard let l = limit, l.amount == nil else { return nil }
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
    /// 기다리는 순서대로 프로젝트 폴더 이름. 모르거나 그릴 수 없는 이름은 "".
    var waitingNames: [String] = [], doneNames: [String] = []

    /// 폴더가 그대로면 파일을 다시 읽지 않는다. 시간이 지나 사라지는 표시가 있어 10초마다는 읽는다.
    struct Cache {
        private var changed: Date?, readAt = Date.distantPast, dismissed = Date.distantPast, value = SessionStatus()

        mutating func read(now: Date = Date(), dismissed: Date, dir: URL = dir) -> SessionStatus {
            var st = stat()
            let m = stat(dir.path, &st) == 0 ? Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9) : nil
            if m == changed, dismissed == self.dismissed, (0..<10).contains(now.timeIntervalSince(readAt)) { return value }
            changed = m; readAt = now; self.dismissed = dismissed
            value = SessionStatus.read(now: now, dismissed: dismissed, dir: dir)
            return value
        }
    }

    static let dir = supportDir.appendingPathComponent("sessions")

    /// 비정상 종료된 세션이 남지 않도록 오래된 상태는 무시한다. dismissed 이전의 완료 표시는 숨긴다.
    static func read(now: Date = Date(), dismissed: Date = .distantPast, dir: URL = dir) -> SessionStatus {
        var s = SessionStatus()
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        var found: [(at: Date, state: String, name: String)] = []
        for f in files {
            guard let at = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            if now.timeIntervalSince(at) > 86400 { try? FileManager.default.removeItem(at: f); continue }
            // 첫 줄은 상태, 둘째 줄은 폴더 이름
            let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            found.append((at, lines[0], lines.count > 1 ? Label.drawable(lines[1]) ?? "" : ""))
        }
        for (at, state, name) in found.sorted(by: { $0.at < $1.at }) {
            let age = now.timeIntervalSince(at)
            switch state {
            case "waiting" where age < 7200: s.waiting += 1; s.waitingNames.append(name)
            case "done" where age < 600 && at > dismissed: s.done += 1; s.doneNames.append(name)
            case "working" where age < 1800: s.working += 1
            default: break
            }
        }
        return s
    }
}
