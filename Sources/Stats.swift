import Foundation
import IOKit
import IOKit.ps

/// 상태 줄 한 칸에 보여줄 수 있는 항목
enum StatItem: String, CaseIterable {
    case cpu, mem, gpu, down, up, disk, read, write, swap, battery, heat, uptime

    static let slots = 4
    static let standard: [StatItem?] = [.cpu, .mem, .down, .up]

    /// 네 칸의 선택. nil은 빈 칸
    static var chosen: [StatItem?] {
        get { UserDefaults.standard.stringArray(forKey: "stats").map(parse) ?? standard }
        set { UserDefaults.standard.set(newValue.map { $0?.rawValue ?? "" }, forKey: "stats") }
    }

    static func parse(_ saved: [String]) -> [StatItem?] {
        var seen: Set<StatItem> = []
        let items = saved.prefix(slots).map { s in StatItem(rawValue: s).flatMap { seen.insert($0).inserted ? $0 : nil } }
        return items + Array(repeating: nil, count: slots - items.count)
    }

    /// 이미 다른 칸에 있는 항목을 고르면 두 칸을 서로 바꾼다.
    static func choose(_ item: StatItem?, at i: Int, in slots: [StatItem?]) -> [StatItem?] {
        var s = slots
        if let item, let j = s.firstIndex(of: item) { s[j] = s[i] }
        s[i] = item
        return s
    }

    var title: String {
        switch self {
        case .cpu: return tr("CPU", "CPU 사용률")
        case .mem: return tr("Memory", "메모리 사용률")
        case .gpu: return tr("GPU", "GPU 사용률")
        case .down: return tr("Download speed", "다운로드 속도")
        case .up: return tr("Upload speed", "업로드 속도")
        case .disk: return tr("Disk space used", "디스크 사용량")
        case .read: return tr("Disk read speed", "디스크 읽기 속도")
        case .write: return tr("Disk write speed", "디스크 쓰기 속도")
        case .swap: return tr("Swap used", "스왑 사용량")
        case .battery: return tr("Battery", "배터리")
        case .heat: return tr("Heat level", "발열 단계")
        case .uptime: return tr("Time since restart", "켜진 시간")
        }
    }

    /// 화면에 쓸 이름, 값, 이름 색, 값 색. 모두 width 안에 들어가야 한다.
    func reading(_ s: SystemStats) -> (label: String, value: String, labelColor: UInt32, color: UInt32) {
        func percent(_ label: String, _ v: Double?, _ warn: Double = 50, _ high: Double = 80) -> (String, String, UInt32, UInt32) {
            guard let v else { return (label, "--", Palette.dim, Palette.dim) }
            let p = min(100, max(0, v * 100))
            return (label, "\(Int(p.rounded()))%", Palette.dim, p >= high ? Palette.red : p >= warn ? Palette.yellow : Palette.green)
        }
        switch self {
        case .cpu: return percent("CPU", s.cpu)
        case .mem: return percent("MEM", s.mem)
        case .gpu: return percent("GPU", s.gpu)
        case .disk: return percent("SSD", s.disk, 75, 90)
        case .down: return ("↓", Scene.rate(s.down), Palette.blue, Palette.text)
        case .up: return ("↑", Scene.rate(s.up), Palette.orange, Palette.text)
        case .read: return ("RD", Scene.rate(s.read), Palette.dim, Palette.text)
        case .write: return ("WR", Scene.rate(s.write), Palette.dim, Palette.text)
        case .swap:
            let g = s.swap / 1_073_741_824
            return ("SWP", g == 0 ? "0G" : String(format: g < 9.95 ? "%.1fG" : "%.0fG", max(g, 0.1)), Palette.dim, Palette.text)
        case .battery:
            guard let b = s.battery else { return ("BAT", "--", Palette.dim, Palette.dim) }
            let p = Int((b * 100).rounded())
            return ("BAT", "\(p)%", Palette.dim, s.charging ? Palette.blue : p <= 20 ? Palette.red : p <= 40 ? Palette.yellow : Palette.green)
        case .heat:
            let i = min(3, max(0, s.heat))
            return ("TMP", ["OK", "WARM", "HOT", "MAX"][i], Palette.dim, [Palette.green, Palette.yellow, Palette.red, Palette.red][i])
        case .uptime:
            let days = Int(s.uptime) / 86400
            return ("UP", days >= 10 ? "\(days)D" : Scene.remaining(s.uptime), Palette.dim, Palette.text)
        }
    }

    /// 값이 바뀌어도 자리가 흔들리지 않게 항목마다 너비를 정해 둔다.
    var width: Int { self == .down || self == .up ? 40 : 47 }
}

/// 관리자 권한도 외부 도구도 필요 없는 값들
enum Hardware {
    private static func properties(_ service: String, _ key: String) -> [[String: Any]] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var found: [[String: Any]] = []
        while case let s = IOIteratorNext(it), s != 0 {
            if let d = IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] { found.append(d) }
            IOObjectRelease(s)
        }
        return found
    }

    static func gpu() -> Double? {
        properties("IOAccelerator", "PerformanceStatistics").compactMap { ($0["Device Utilization %"] as? NSNumber)?.doubleValue }.max().map { $0 / 100 }
    }

    /// 켜진 뒤 읽고 쓴 바이트
    static func diskBytes() -> (read: Double, write: Double) {
        properties("IOBlockStorageDriver", "Statistics").reduce((0, 0)) { sum, d in
            (sum.0 + ((d["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0), sum.1 + ((d["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0))
        }
    }

    /// Finder처럼 필요하면 비울 수 있는 공간은 빈 것으로 본다.
    static func diskUsed() -> Double? {
        guard let v = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity, total > 0, let free = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return 1 - Double(free) / Double(total)
    }

    /// 배터리가 없는 Mac이면 nil. charging은 전원이 연결된 상태
    static func battery() -> (level: Double, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Double, let full = d[kIOPSMaxCapacityKey] as? Double, full > 0 else { continue }
            return (now / full, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    static func swapUsed() -> Double {
        var x = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &x, &n, nil, 0) == 0 ? Double(x.xsu_used) : 0
    }

    static func uptime() -> TimeInterval {
        var b = timeval(), n = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &b, &n, nil, 0) == 0 ? max(0, Date().timeIntervalSince1970 - Double(b.tv_sec)) : 0
    }
}
