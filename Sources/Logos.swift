/// 로고를 9x9 도트로 옮긴 것
struct Logo {
    let rows: [String], colors: [Character: UInt32]

    /// Claude Code 시작 화면의 마스코트
    static let claude = Logo(rows: [
        ".........",
        ".#######.",
        ".#.###.#.",
        ".#.###.#.",
        "#########",
        ".#######.",
        ".#######.",
        ".#.#.#.#.",
        ".........",
    ], colors: ["#": 0xD97757])

    static let openAI = Logo(rows: [
        "..####...",
        ".#...###.",
        "#..##...#",
        "#.#..##.#",
        "#.#...#.#",
        "#.##..#.#",
        "#...##..#",
        ".###...#.",
        "...####..",
    ], colors: ["#": 0xFFFFFF])

    /// 파란 아치 위쪽에 초록·노랑·빨강이 번지는 모양
    static let antigravity = Logo(rows: [
        "....Y....",
        "...GYR...",
        "...GYR...",
        "..GCPRR..",
        "..CCPPP..",
        "..BBBBB..",
        ".BB...BB.",
        ".BB...BB.",
        "BB.....BB",
    ], colors: ["G": 0x8FC04A, "Y": 0xF5B83D, "R": 0xE8553D, "C": 0x45A5D0, "P": 0x8A7AD0, "B": 0x3186FF])

    /// 빛을 받는 면이 다른 정육면체
    static let cursor = Logo(rows: [
        "....W....",
        "..WWWWW..",
        "WWWWWWWWW",
        "GWWWWWWWD",
        "GGGWWWDDD",
        "GGGGWDDDD",
        "GGGGWDDDD",
        "..GGWDD..",
        "....W....",
    ], colors: ["W": 0xF4F4F4, "G": 0xA9A9AF, "D": 0x6B6B73])

    /// 고글을 쓴 얼굴
    static let copilot = Logo(rows: [
        ".........",
        ".PPP.BBB.",
        "PP.P.B.BB",
        "PP.P.B.BB",
        ".PPPPBBB.",
        "PWWWWWWWB",
        "PWKWWWKWB",
        "PWKWWWKWB",
        ".PPPBBBB.",
    ], colors: ["P": 0xB57BFF, "B": 0x5AA9FF, "W": 0xE8E6F5, "K": 0x2A2440])

    /// 비스듬한 획이 가로지르는 고리
    static let grok = Logo(rows: [
        "........#",
        "..####.#.",
        ".#....#..",
        "#....#.#.",
        "#...#..#.",
        "#..#...#.",
        "..#...#..",
        ".#.###...",
        "#........",
    ], colors: ["#": 0xFFFFFF])

    /// 물을 뿜는 고래
    static let deepSeek = Logo(rows: [
        ".........",
        "......#.#",
        ".###..###",
        "#####..#.",
        "##W###.#.",
        "########.",
        "#######..",
        ".#####...",
        ".........",
    ], colors: ["#": 0x5B7BFF, "W": 0xFFFFFF])

    /// 가운데가 빛나는 육각형
    static let qwen = Logo(rows: [
        "....P....",
        "..PP.PP..",
        "PP.....PP",
        "P..LLL..P",
        "P..L.L..P",
        "P..LLL..P",
        "PP.....PP",
        "..PP.PP..",
        "....P....",
    ], colors: ["P": 0x8472FF, "L": 0xC4BAFF])

    /// 높이가 다른 소리 막대
    static let miniMax = Logo(rows: [
        "....O....",
        "..R.O....",
        "..R.O.Y..",
        "R.R.O.Y.Y",
        "R.R.O.Y.Y",
        "R.R.O.Y.Y",
        "..R.O.Y..",
        "....O.Y..",
        "....O....",
    ], colors: ["R": 0xF0437A, "O": 0xF7655A, "Y": 0xFF9150])

    /// Meta의 무한대 고리
    static let muse = Logo(rows: [
        ".........",
        ".........",
        ".BB...CC.",
        "B..B.C..C",
        "B...B...C",
        "B..C.B..C",
        ".CC...BB.",
        ".........",
        ".........",
    ], colors: ["B": 0x2E86FF, "C": 0x5CC2FF])
}

extension Account.Kind {
    var logo: Logo {
        switch self {
        case .claude: return .claude
        case .codex: return .openAI
        case .agy: return .antigravity
        case .cursor: return .cursor
        case .copilot: return .copilot
        case .grok: return .grok
        case .deepseek: return .deepSeek
        case .qwen: return .qwen
        case .minimax: return .miniMax
        case .muse: return .muse
        }
    }

    /// 설정 창은 배경이 밝을 수 있어 흰 로고를 회색으로 그린다.
    var logoOnWindow: [Character: UInt32] { [.codex, .grok].contains(self) ? ["#": 0x8E8E93] : self == .cursor ? ["W": 0xB8B8BE, "G": 0x8E8E93, "D": 0x5C5C62] : logo.colors }

    /// 작업 이름의 색
    var sessionTint: UInt32 { self == .claude ? Palette.orange : tint }

    /// 위젯에 쓰는 이름 색. Claude는 계정마다 다르다.
    var tint: UInt32 {
        switch self {
        case .claude, .codex, .cursor, .grok: return Palette.text
        case .agy: return Palette.blue
        case .copilot: return 0xC9A2FF
        case .deepseek: return 0x8AA0FF
        case .qwen: return 0xB3A6FF
        case .minimax: return 0xFF8A76
        case .muse: return 0x6FC0FF
        }
    }
}
