import Foundation

/// 화면에 쓰는 계정 이름. 팀 계정은 조직 이름, 개인 계정은 서비스 이름(CLAUDE, CODEX, AGY)을 보여준다.
enum Label {
    /// 조직 이름들이 같은 말로 시작하면("Acme-North", "Acme-South") 그 부분을 뺀다.
    static func make(orgs: [Service: String]) -> [Service: String] {
        var words = orgs.mapValues { $0.uppercased().split(whereSeparator: { " -_/".contains($0) }).map(String.init) }
            .filter { !$0.value.isEmpty }
        while Set(words.values).count > 1, let first = words.values.first?.first,
              words.values.allSatisfy({ $0.count > 1 && $0[0] == first }) {
            words = words.mapValues { Array($0.dropFirst()) }
        }
        // 픽셀 글꼴에 없는 글자뿐이면 서비스 이름을 쓴다.
        return words.mapValues { $0.joined(separator: " ").filter(Canvas.canDraw).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.value.isEmpty }
    }

    static func short(_ s: String, _ max: Int) -> String {
        String(s.prefix(max)).trimmingCharacters(in: .whitespaces)
    }
}
