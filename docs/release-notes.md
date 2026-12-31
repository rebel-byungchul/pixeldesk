- **Codex and agy sessions get a character too**, next to Claude Code. Turn each on in Settings > Character > Show sessions. The name's color tells the CLI: orange for Claude Code, white for Codex, blue for agy.
- Codex runs new hooks only after you approve them: run `codex`, type `/hooks` and approve the ones from PixelDesk. Settings shows if they still wait for approval.
- agy does not report when it waits for you, so only working and done are shown.
- Sessions of accounts with a separate login are included.

The app is not notarized by Apple. The first time, choose **Open Anyway** in System Settings > Privacy & Security, or run `xattr -dr com.apple.quarantine /Applications/PixelDesk.app`.

---

이제 Codex와 agy 작업도 캐릭터로 나옵니다. 설정 > 캐릭터 > 작업 상태 표시에서 켜세요. Codex는 `codex`를 실행해 `/hooks`를 입력하고 PixelDesk 훅을 승인해야 합니다.
