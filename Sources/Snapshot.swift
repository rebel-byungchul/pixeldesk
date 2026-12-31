import AppKit

/// --snapshot out.png [demo|empty] : 창 없이 한 장 그려 저장 (디자인 확인용)
func snapshot(_ path: String, _ mode: String?) {
    var s = SceneState()
    // 디자인 확인용: -stats '(gpu,battery,heat,uptime)' -twelveHour YES -walker cat|dog|duck|slime|ghost|dino|robot -mood sleep|walk|run -status waiting|done|working -celebrate YES
    s.mood = Mood(UserDefaults.standard.string(forKey: "mood").flatMap(Mood.Kind.init) ?? .walk)
    switch UserDefaults.standard.string(forKey: "status") {
    case "waiting": s.status.waiting = 2; s.status.waitingNames = ["WEB-APP", "SERVER"]
    case "done": s.status.done = 1; s.status.doneNames = ["WEB-APP"]
    case "working": s.status.working = 1
    default: break
    }
    if UserDefaults.standard.bool(forKey: "celebrate") { s.celebrateUntil = .distantFuture }
    if mode == "demo" || mode == "empty" {
        // -demo "claude:2,codex:1,agy:1" -teams NO
        for part in (UserDefaults.standard.string(forKey: "demo") ?? "claude:2,codex:1,agy:1").split(separator: ",") {
            let p = part.split(separator: ":")
            if let k = Account.Kind(rawValue: String(p[0])) { for _ in 0..<(Int(p[1]) ?? 0) { _ = s.accounts.add(k, shared: k != .claude && !k.usesKey && s.accounts.of(k).isEmpty) } }
        }
    }
    if mode == "demo" {
        s.stats = SystemStats(cpu: 0.42, mem: 0.63, down: 12.4e6, up: 384_000, gpu: 0.23, disk: 0.48, battery: 0.87,
                              read: 3.2e6, write: 850_000, swap: 1.3e9, uptime: 273_000, heat: 1)
        let now = Date(), teams = UserDefaults.standard.object(forKey: "teams") == nil || UserDefaults.standard.bool(forKey: "teams")
        func l(_ p: Double, _ t: TimeInterval, age: TimeInterval = 0) -> Limit { Limit(percent: p, resetsAt: now + t, updatedAt: now - age) }
        let names = ["North", "South", "West", "East", "Center"]
        for (i, a) in s.accounts.all.enumerated() {
            if [.claude, .codex].contains(a.kind), teams { s.usage.orgs[a.id] = "Acme-" + names[i % names.count] }
            switch (a.kind, i) {
            case (.claude, 1): s.usage.values[a.id] = AccountUsage(fiveHour: l(100, -5), week: l(83, 200_000, age: 7200), fable: l(100, 604_700)); s.usage.failures[a.id] = 2
            case (.claude, 3): s.usage.values[a.id] = AccountUsage(needsLogin: true)
            case (.claude, _): s.usage.values[a.id] = AccountUsage(fiveHour: l(34, 9_990), week: l(57, 604_700), fable: l(12, 604_700))
            case (.codex, _): s.usage.values[a.id] = AccountUsage(week: l(81, 90_000))
            case (.agy, _): s.usage.values[a.id] = AccountUsage(week: l(8, 400_000))
            case (.deepseek, _): s.usage.values[a.id] = AccountUsage(week: Limit(percent: 0, resetsAt: nil, updatedAt: now, amount: "$12.34"))
            case (.cursor, _), (.copilot, _): var m = l(a.kind == .cursor ? 46 : 72, 1_100_000); m.window = "MONTH"; s.usage.values[a.id] = AccountUsage(week: m)
            case (.minimax, _), (.muse, _): s.usage.values[a.id] = AccountUsage(fiveHour: l(64, 7_000), week: l(31, 300_000))
            default: s.usage.values[a.id] = AccountUsage(week: l(a.kind == .grok ? 28 : 53, 250_000))
            }
        }
    } else if mode != "empty" {
        let sm = SystemSampler(); _ = sm.sample(); Thread.sleep(forTimeInterval: 1)
        s.stats = sm.sample()
        s.accounts = .load()
        for a in s.accounts.shown {
            s.usage.values[a.id] = try? a.usage()
            s.usage.orgs[a.id] = s.usage.values[a.id]?.org.flatMap { $0.isEmpty ? nil : $0 }
        }
        s.now = Date()
    }
    let ctx = CGContext(data: nil, width: 960, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .none
    ctx.draw(Scene.render(s).image()!, in: CGRect(x: 0, y: 0, width: 960, height: 640))
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: path))
    print("cpu \(s.stats.cpu) mem \(s.stats.mem) down \(s.stats.down) up \(s.stats.up)\n\(s.usage)")
}
