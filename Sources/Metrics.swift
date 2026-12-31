import Darwin
import Foundation

struct SystemStats: Equatable {
    var cpu = 0.0, mem = 0.0, down = 0.0, up = 0.0
    /// 읽을 수 없으면 nil (배터리가 없는 Mac 등)
    var gpu: Double?, disk: Double?, battery: Double?
    var charging = false, read = 0.0, write = 0.0, swap = 0.0, uptime = 0.0, heat = 0
}

/// 조회에 실패한 이유
enum Failure: Error, Equatable {
    case notRunnable, timeout, exit(Int32), format, noLimit

    var text: String {
        switch self {
        case .notRunnable: return tr("The CLI could not be started", "CLI를 실행하지 못함")
        case .timeout: return tr("The CLI did not answer in time", "CLI가 제때 응답하지 않음")
        case .exit(let code): return tr("The CLI failed (code \(code))", "CLI 오류 (코드 \(code))")
        case .format: return tr("No usage in the reply (server problem, or the CLI changed)", "응답에 사용량이 없음 (서버 문제이거나 CLI가 바뀜)")
        case .noLimit: return tr("This plan reports no usage limit", "이 요금제는 사용 한도를 알려주지 않음")
        }
    }
}

/// 시간이 지나면 종료시키고, 종료 신호를 무시하면 2초 뒤 강제로 끝낸다.
func stop(_ p: Process, after t: TimeInterval) -> DispatchWorkItem {
    let work = DispatchWorkItem {
        guard p.isRunning else { return }
        p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            guard p.isRunning else { return }
            let pid = p.processIdentifier
            // 자식이 출력을 붙잡고 있지 않도록, 따로 묶여 있으면 묶음째 끝낸다.
            if getpgid(pid) == pid { kill(-pid, SIGKILL) }
            kill(pid, SIGKILL)
        }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + t, execute: work)
    return work
}

/// 자식 프로세스를 실행해 stdout을 돌려준다.
func runTool(_ url: URL, _ args: [String], env: [String: String]? = nil, cwd: URL? = nil, timeout: TimeInterval,
             anyStatus: Bool = false, input: Data? = nil, errors: Bool = false) throws -> Data {
    let p = Process(), out = Pipe(), start = Date()
    p.executableURL = url; p.arguments = args
    if let env { p.environment = env }
    p.currentDirectoryURL = cwd ?? home
    let feed = input.map { _ in Pipe() }
    p.standardInput = feed ?? FileHandle.nullDevice; p.standardOutput = out
    p.standardError = errors ? out : FileHandle.nullDevice // errors: 오류 문구도 함께 받는다
    guard (try? p.run()) != nil else { throw Failure.notRunnable }
    let limit = stop(p, after: timeout)
    if let feed, let input { try? feed.fileHandleForWriting.write(contentsOf: input); try? feed.fileHandleForWriting.close() }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); limit.cancel()
    if p.terminationReason == .uncaughtSignal || p.terminationStatus != 0, Date().timeIntervalSince(start) >= timeout { throw Failure.timeout }
    guard p.terminationStatus == 0 || anyStatus else { throw Failure.exit(p.terminationStatus) }
    return data
}

/// 종료 코드만 필요할 때. 실행하지 못했거나 시간이 초과되면 nil.
func exitCode(_ url: URL, _ args: [String], env: [String: String]? = nil, timeout: TimeInterval) -> Int32? {
    let p = Process()
    p.executableURL = url; p.arguments = args
    if let env { p.environment = env }
    p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let limit = stop(p, after: timeout)
    p.waitUntilExit(); limit.cancel()
    return p.terminationReason == .exit ? p.terminationStatus : nil
}

/// CPU·메모리·네트워크. 호출 간 차이로 비율과 속도를 계산한다. nettop을 기다리므로 메인 스레드 밖에서 부른다.
final class SystemSampler {
    private var lastCPU: (busy: UInt32, total: UInt32)?
    private var lastNet: [String: (rx: Double, tx: Double, seen: TimeInterval)] = [:]
    private var rate = (0.0, 0.0)
    private var lastTime: TimeInterval?
    private let host = mach_host_self()

    private var lastDisk: (read: Double, write: Double, at: TimeInterval)?
    private var diskUsed: (value: Double?, at: TimeInterval)?

    /// 고른 항목만 잰다. CPU는 캐릭터가 쓰므로 항상 잰다.
    /// network가 false면 외부 도구를 실행하지 않고 지난 속도를 그대로 쓴다.
    func sample(_ items: Set<StatItem> = Set(StatItem.allCases), network measure: Bool = true) -> SystemStats {
        var s = SystemStats()
        let t = ProcessInfo.processInfo.systemUptime
        s.cpu = cpu()
        if items.contains(.mem) { s.mem = memory() }
        if items.contains(.down) || items.contains(.up) {
            if measure { rate = network() }
            (s.down, s.up) = rate
        }
        if items.contains(.gpu) { s.gpu = Hardware.gpu() }
        if items.contains(.disk) {
            if diskUsed.map({ t - $0.at >= 60 }) ?? true { diskUsed = (Hardware.diskUsed(), t) } // 느려서 1분에 한 번만
            s.disk = diskUsed?.value
        }
        if items.contains(.read) || items.contains(.write) {
            let b = Hardware.diskBytes()
            // 외장 디스크를 빼면 합계가 줄 수 있다.
            if let l = lastDisk, t > l.at { s.read = max(0, b.read - l.read) / (t - l.at); s.write = max(0, b.write - l.write) / (t - l.at) }
            lastDisk = (b.read, b.write, t)
        }
        if items.contains(.swap) { s.swap = Hardware.swapUsed() }
        if items.contains(.battery), let b = Hardware.battery() { s.battery = b.level; s.charging = b.charging }
        if items.contains(.heat) { s.heat = ProcessInfo.processInfo.thermalState.rawValue }
        if items.contains(.uptime) { s.uptime = Hardware.uptime() }
        return s
    }

    private func cpu() -> Double {
        var info = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks // user, system, idle, nice
        let busy = t.0 &+ t.1 &+ t.3, total = busy &+ t.2
        defer { lastCPU = (busy, total) }
        guard let l = lastCPU, total != l.total else { return 0 }
        return Double(busy &- l.busy) / Double(total &- l.total)
    }

    /// 활성 상태 보기의 "사용된 메모리"와 같은 정의: 앱 + 와이어드 + 압축
    private func memory() -> Double {
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let pages = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            + Double(vm.wire_count) + Double(vm.compressor_page_count)
        return pages * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory)
    }

    /// macOS 27에서 en0의 수신 바이트 카운터(getifaddrs/netstat)가 늘지 않아 nettop의 프로세스별 값을 쓴다.
    private func network() -> (Double, Double) {
        guard let d = try? runTool(URL(fileURLWithPath: "/usr/bin/nettop"),
                              ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out", "-t", "wifi", "-t", "wired"], timeout: 5)
        else { return (0, 0) }
        let t = ProcessInfo.processInfo.systemUptime
        var rx = 0.0, tx = 0.0
        for line in String(decoding: d, as: UTF8.self).split(separator: "\n").dropFirst() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false) // 이름.pid,수신,송신,
            guard f.count >= 4, let i = Double(f[f.count - 3]), let o = Double(f[f.count - 2]) else { continue }
            let key = f.dropLast(3).joined(separator: ",")
            let l = lastNet[key] ?? (0, 0, 0)
            rx += max(0, i - l.rx); tx += max(0, o - l.tx)
            lastNet[key] = (i, o, t)
        }
        // 목록에서 빠졌다 돌아와도 튀지 않도록 한동안 기억하되, 끝난 프로세스가 계속 쌓이지 않게 한다.
        if lastNet.count > 500 { lastNet = lastNet.filter { t - $0.value.seen < 3600 } }
        defer { lastTime = t }
        guard let lt = lastTime, t > lt else { return (0, 0) }
        return (rx / (t - lt), tx / (t - lt))
    }
}
