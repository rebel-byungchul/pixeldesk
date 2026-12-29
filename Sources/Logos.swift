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
}
