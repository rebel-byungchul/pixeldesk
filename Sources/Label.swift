import Foundation

/// 화면에 쓰는 계정 이름. 팀 계정은 조직 이름, 개인 계정은 서비스 이름(CLAUDE, CODEX, AGY)을 보여준다.
enum Label {
    /// 조직 이름들이 같은 말로 시작하면("Acme-North", "Acme-South") 그 부분을 뺀다.
    static func make(orgs: [String: String]) -> [String: String] {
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

    /// 화면에 쓸 이름. 같은 서비스에서 이름이 겹치면 번호를 붙인다(CLAUDE1, CLAUDE2).
    static func name(_ a: Account, among all: [Account], _ labels: [String: String], max: Int) -> String {
        func base(_ a: Account) -> String { short(labels[a.id] ?? a.kind.rawValue.uppercased(), max) }
        let me = base(a), same = all.filter { $0.kind == a.kind && base($0) == me }
        guard same.count > 1, let i = same.firstIndex(of: a) else { return me }
        let n = String(i + 1)
        return short(me, max - n.count) + n
    }
}
