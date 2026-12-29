import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let supportDir = home.appendingPathComponent("Library/Application Support/PixelDesk")

/// 메뉴와 안내 문구. 시스템 언어가 한국어면 한국어, 아니면 영어.
func tr(_ en: String, _ ko: String) -> String { Locale.preferredLanguages.first?.hasPrefix("ko") == true ? ko : en }

/// 공식 CLI를 찾는다. 자동 실행된 앱은 셸의 PATH를 받지 못하므로 흔한 설치 위치를 직접 살핀다.
enum CLI {
    static func dirs(home: URL = home, extra: String? = UserDefaults.standard.string(forKey: "cliPath")) -> [String] {
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? [])
            .filter { $0.hasPrefix("v") }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let inHome = [".local/bin", ".claude/local", ".npm-global/bin", ".bun/bin", ".volta/bin", ".local/share/mise/shims",
                      ".asdf/shims", ".local/share/fnm/aliases/default/bin", "Library/pnpm", ".cargo/bin"]
        return (extra ?? "").split(separator: ":").map { NSString(string: String($0)).expandingTildeInPath }
            + inHome.map { home.appendingPathComponent($0).path }
            + ["/opt/homebrew/bin", "/usr/local/bin"]
            + versions.map { nvm.appendingPathComponent("\($0)/bin").path }
    }

    static func find(_ name: String, in dirs: [String] = dirs()) -> URL? {
        dirs.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }.first {
            var dir: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &dir) && !dir.boolValue
                && FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    /// npm으로 설치한 CLI는 같은 폴더의 node가 필요하다.
    static func path(for tool: URL) -> String {
        ([tool.deletingLastPathComponent().path] + dirs() + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    }
}
