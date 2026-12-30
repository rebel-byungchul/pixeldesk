import Foundation

/// 정한 시간 동안 화면을 어둡게 한다. 시각은 자정부터 센 분.
struct Night: Equatable {
    var on = false, from = 22 * 60, to = 7 * 60
    /// 어두울 때의 밝기(0.1~0.8)
    var brightness = 0.35

    /// 자정을 넘는 시간대도 된다. 시작과 끝이 같으면 하루 종일.
    func covers(_ minute: Int) -> Bool {
        from < to ? (from..<to).contains(minute) : minute >= from || minute < to
    }

    /// 화면을 덮을 검은 막의 진하기
    func shade(_ now: Date, calendar: Calendar = .current) -> Double {
        let d = calendar.dateComponents([.hour, .minute], from: now)
        return on && covers(d.hour! * 60 + d.minute!) ? 1 - brightness : 0
    }

    static func load(_ d: UserDefaults = .standard) -> Night {
        var n = Night(); n.on = d.bool(forKey: "night")
        func minute(_ k: String, _ v: inout Int) { if let m = d.object(forKey: k) as? Int, (0..<1440).contains(m) { v = m } }
        minute("nightFrom", &n.from); minute("nightTo", &n.to)
        if let b = d.object(forKey: "nightBrightness") as? Double { n.brightness = min(0.8, max(0.1, b)) }
        return n
    }

    func save(_ d: UserDefaults = .standard) {
        d.set(on, forKey: "night"); d.set(from, forKey: "nightFrom"); d.set(to, forKey: "nightTo"); d.set(brightness, forKey: "nightBrightness")
    }
}
