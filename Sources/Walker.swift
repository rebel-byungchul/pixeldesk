import Foundation

/// 화면 가운데를 걸어 다니는 캐릭터. 16x10 도트, 다리 두 동작.
enum Walker: String, CaseIterable {
    case claude, cat, dog, duck, slime, ghost, dino, robot

    var title: String {
        switch self {
        case .claude: return tr("Claude mascot", "Claude 마스코트")
        case .cat: return tr("Cat", "고양이")
        case .dog: return tr("Dog", "강아지")
        case .duck: return tr("Duck", "오리")
        case .slime: return tr("Slime", "슬라임")
        case .ghost: return tr("Ghost", "유령")
        case .dino: return tr("Dinosaur", "공룡")
        case .robot: return tr("Robot", "로봇")
        }
    }

    /// Claude와 고양이는 한 가지 색이라 아래에 따로 그린다.
    private var sprites: Sprites? {
        switch self {
        case .claude, .cat: return nil
        case .dog: return .dog
        case .duck: return .duck
        case .slime: return .slime
        case .ghost: return .ghost
        case .dino: return .dino
        case .robot: return .robot
        }
    }

    /// 고른 캐릭터는 저장되어 다시 켜도 유지된다.
    static var selected: Walker {
        get { UserDefaults.standard.string(forKey: "walker").flatMap(Walker.init) ?? .claude }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "walker") }
    }

    var colors: [Character: UInt32] { sprites?.colors ?? ["#": self == .claude ? 0xD97757 : Palette.orange] }

    func frame(_ step: Int, asleep: Bool = false) -> [String] {
        if let s = sprites { return asleep ? s.sleep : s.walk[step % 2] }
        if self == .cat { return asleep ? Self.catAsleep : Self.catBody + Self.catLegs[step % 2] }
        return asleep ? Self.claudeAsleep : Self.claudeBody + Self.claudeLegs[step % 2]
    }

    private static let claudeBody = [
        "..############..",
        "..############..",
        "..##.######.##..",
        "..##.######.##..",
        "################",
        "################",
        "..############..",
        "..############..",
    ]
    private static let claudeLegs = [["...#.#....#.#...", "...#......#....."], ["...#.#....#.#...", ".....#......#..."]]

    private static let catBody = [
        "...........#..#.",
        "...........####.",
        "#..........#.#.#",
        "#.........######",
        ".#.############.",
        "..#############.",
        "...############.",
        "...###########..",
    ]
    private static let catLegs = [["...#.#....#.#...", "..#...#..#...#.."], ["....##....##....", "....#.#..#.#...."]]

    /// 말풍선을 띄울 때의 동작. Claude는 팔을 흔들고 고양이는 제자리에서 뛴다.
    func calling(_ step: Int) -> [String] {
        if let s = sprites { return s.call[step % 2] }
        let legs = ["...#.#....#.#...", "...#.#....#.#..."]
        if self == .cat { return Self.catBody + legs }
        return (step % 2 == 0 ? Self.claudeBody : Self.claudeWave) + legs
    }

    private static let claudeWave = [
        "..############..",
        "..############.#",
        "..##.######.####",
        "..##.######.###.",
        "##############..",
        "##############..",
        "..############..",
        "..############..",
    ]
    private static let claudeAsleep = [
        "................",
        "................",
        "..############..",
        "..############..",
        "..############..",
        "..#..######..#..",
        "################",
        "################",
        "..############..",
        "..############..",
    ]
    private static let catAsleep = [
        "................",
        "................",
        "................",
        "................",
        "........#.....#.",
        "....###.##...##.",
        "...############.",
        ".########..#..#.",
        ".##############.",
        "..############..",
    ]
}

/// CPU 평균으로 정하는 상태. 들어가고 나오는 기준을 달리해 경계에서 깜빡이지 않게 한다.
struct Mood {
    enum Kind: String { case sleep, walk, run }
    private(set) var kind = Kind.walk
    private var average: Double?
    private var calm = 0

    init(_ kind: Kind = .walk) { self.kind = kind }

    /// 2초마다 부른다.
    mutating func update(cpu: Double) {
        let a = average.map { ($0 + cpu) / 2 } ?? cpu
        average = a
        calm = a < 0.11 ? calm + 1 : 0
        switch kind {
        case .sleep: if a >= 0.15 { kind = a >= 0.8 ? .run : .walk }
        case .walk: if a >= 0.8 { kind = .run } else if calm >= 5 { kind = .sleep }
        case .run: if a < 0.7 { kind = .walk }
        }
    }
}
