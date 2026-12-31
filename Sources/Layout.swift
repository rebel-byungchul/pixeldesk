import CoreGraphics

/// 화면 비율에 맞춘 배치. 도트 크기를 정수 배로 정하고, 남는 만큼 캔버스의 도트 수를 늘려 화면을 채운다.
struct Layout: Equatable {
    enum Kind { case standard, wide, tall }
    struct Box: Equatable { var x: Int, y: Int, w: Int, h: Int }

    var kind = Kind.standard, width = Canvas.width, height = Canvas.height
    /// 캐릭터가 걷는 띠의 맨 윗줄과 AI 칸
    var stage = 51, panel = Box(x: 6, y: 74, w: 228, h: 84)

    static let normal = Layout()

    /// 화면 픽셀 크기에 맞는 배치와 도트 하나의 크기
    static func fit(_ w: Double, _ h: Double) -> (layout: Layout, dot: Double) {
        guard w >= 1, h >= 1 else { return (normal, 1) }
        let kind: Kind = w / h >= 2.2 ? .wide : w / h <= 0.8 ? .tall : .standard
        let least = kind == .wide ? (426.0, 106.0) : kind == .tall ? (150.0, 360.0) : (Double(Canvas.width), Double(Canvas.height))
        let exact = min(w / least.0, h / least.1), dot = exact >= 1 ? exact.rounded(.down) : exact
        return (Layout(kind, Int(w / dot + 1e-6), Int(h / dot + 1e-6)), dot)
    }

    init() {}

    init(_ kind: Kind, _ w: Int, _ h: Int) {
        self.kind = kind; width = w; height = h
        switch kind {
        case .standard:
            let top = 74 + (h - 160) / 4
            stage = top - 23; panel = Box(x: 6, y: top, w: w - 12, h: h - top - 2)
        case .wide:
            // 캐릭터가 맨 아래를 끝에서 끝까지 걷는다.
            stage = h - 20; panel = Box(x: 196, y: 6, w: w - 200, h: h - 31)
        case .tall:
            stage = clockHeight + 38 + 4 * 13; panel = Box(x: 6, y: stage + 24, w: w - 12, h: h - stage - 28)
        }
    }

    /// 아주 긴 세로 화면에서는 시와 분을 위아래로 크게 쓴다.
    var stackedClock: Bool { kind == .tall && height * 2 >= width * 5 }
    var clockScale: Int { stackedClock ? (width - 16) / 11 : kind == .tall ? (width - 8) / 29 : kind == .wide ? 4 : 5 }
    var clockHeight: Int { stackedClock ? clockScale * 15 + 8 : clockScale * 7 + 8 }
}
