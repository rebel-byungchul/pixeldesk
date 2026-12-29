import Darwin
import Foundation

struct SystemStats: Equatable { var cpu = 0.0, mem = 0.0, down = 0.0, up = 0.0 }

/// 자식 프로세스를 실행해 stdout을 돌려준다. timeout이 지나면 종료시킨다.
func runTool(_ url: URL, _ args: [String], env: [String: String]? = nil, cwd: URL? = nil, timeout: TimeInterval,
             anyStatus: Bool = false) -> Data? {
    let p = Process(), out = Pipe()
    p.executableURL = url; p.arguments = args
    if let env { p.environment = env }
    p.currentDirectoryURL = cwd ?? FileManager.default.homeDirectoryForCurrentUser
    p.standardInput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardOutput = out
    guard (try? p.run()) != nil else { return nil }
    let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); kill.cancel()
    return p.terminationStatus == 0 || anyStatus ? data : nil
}

/// 종료 코드만 필요할 때. 실행하지 못했거나 시간이 초과되면 nil.
func exitCode(_ url: URL, _ args: [String], env: [String: String]? = nil, timeout: TimeInterval) -> Int32? {
    let p = Process()
    p.executableURL = url; p.arguments = args
    if let env { p.environment = env }
    p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
    p.waitUntilExit(); kill.cancel()
    return p.terminationReason == .exit ? p.terminationStatus : nil
}

/// CPU·메모리·네트워크. 호출 간 차이로 비율과 속도를 계산한다. nettop을 기다리므로 메인 스레드 밖에서 부른다.
final class SystemSampler {
    private var lastCPU: (busy: UInt32, total: UInt32)?
    private var lastNet: [String: (rx: Double, tx: Double, seen: TimeInterval)] = [:]
    private var rate = (0.0, 0.0)
    private var lastTime: TimeInterval?
    private let host = mach_host_self()

    /// network가 false면 외부 도구를 실행하지 않고 지난 속도를 그대로 쓴다.
    func sample(network measure: Bool = true) -> SystemStats {
        var s = SystemStats()
        s.cpu = cpu(); s.mem = memory()
        if measure { rate = network() }
        (s.down, s.up) = rate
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
        guard let d = runTool(URL(fileURLWithPath: "/usr/bin/nettop"),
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
