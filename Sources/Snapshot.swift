import AppKit

/// --snapshot out.png [demo|empty] : 창 없이 한 장 그려 저장 (디자인 확인용)
func snapshot(_ path: String, _ mode: String?) {
    var s = SceneState()
    // 디자인 확인용: -stats '(gpu,battery,heat,uptime)' -twelveHour YES -walker cat|dog|duck|slime|ghost|dino|robot -mood sleep|walk|run -status waiting|done|working|crew|crew5 -celebrate YES
    s.mood = Mood(UserDefaults.standard.string(forKey: "mood").flatMap(Mood.Kind.init) ?? .walk)
    switch UserDefaults.standard.string(forKey: "status") {
    case "waiting": s.status.waiting = 2; s.status.waitingNames = ["WEB-APP", "SERVER"]
    case "done": s.status.done = 1; s.status.doneNames = ["WEB-APP"]
    case "working": s.status.working = 1
    case "crew": s.status = Demo.crew(.working, .waiting, .working)
    case "crew5": s.status = Demo.crew(.working, .waiting, .working, .done, .working)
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
        if teams { s.usage.orgs = Demo.orgs(s.accounts.all) }
        for (i, a) in s.accounts.all.enumerated() {
            switch (a.kind, i) {
            // 실패, 초기화 지남, 로그인 필요도 함께 확인한다. -ok YES면 뺀다.
            case (.claude, 1) where !UserDefaults.standard.bool(forKey: "ok"):
                s.usage.values[a.id] = AccountUsage(fiveHour: l(100, -5), week: l(83, 200_000, age: 7200), fable: l(100, 604_700)); s.usage.failures[a.id] = 2
            case (.claude, 3): s.usage.values[a.id] = AccountUsage(needsLogin: true)
            default: s.usage.values[a.id] = Demo.usage(a.kind, i, now)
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
    // -size 1920x480: 그 모니터에서 보이는 모습
    let size = (UserDefaults.standard.string(forKey: "size") ?? "960x640").split(separator: "x").compactMap { Double($0) }
    guard size.count == 2, size.allSatisfy({ (1...8000).contains($0) }) else { print("-size WIDTHxHEIGHT"); exit(1) }
    let (layout, dot) = Layout.fit(size[0], size[1]), w = Double(layout.width) * dot, h = Double(layout.height) * dot
    s.layout = layout
    if let x = UserDefaults.standard.string(forKey: "x").flatMap(Double.init) { s.walkerX = x }
    let ctx = CGContext(data: nil, width: Int(size[0]), height: Int(size[1]), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .none
    ctx.setFillColor(CGColor(srgbRed: 0x12 / 255, green: 0x12 / 255, blue: 0x1F / 255, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: size[0], height: size[1]))
    ctx.draw(Scene.render(s).image()!, in: CGRect(x: ((size[0] - w) / 2).rounded(.down), y: ((size[1] - h) / 2).rounded(.down), width: w, height: h))
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: path))
    print("cpu \(s.stats.cpu) mem \(s.stats.mem) down \(s.stats.down) up \(s.stats.up)\n\(s.usage)")
}
