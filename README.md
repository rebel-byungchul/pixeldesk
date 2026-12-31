# PixelDesk

[한국어](README.ko.md)

**Turn a spare mini monitor into a pixel-art AI dashboard for your Mac.** No extra board and no firmware: plug in any small screen and it shows the time, system stats and your AI usage limits (Claude, Codex, agy, Cursor, Copilot, Grok, DeepSeek, Qwen, MiniMax, Muse), with a mascot that walks at the speed of your CPU. No monitor? It also runs as a small floating window.

![PixelDesk](docs/demo.gif)

The layout follows the shape of the monitor: 3:2, 16:9, wide bars such as 1920x480, and tall screens such as 480x1920.

![Wide, 3:2 and tall monitors](docs/monitors.png)

## Requirements
- macOS 13 or later, on Apple silicon or Intel. Tested on macOS 27 with Apple silicon; on older versions and Intel it builds but has not been tried yet.
- The official CLI of each service you want to see (the commands are listed [below](#where-the-numbers-come-from)). DeepSeek has none and needs an API key instead. Common install locations are searched (`~/.local/bin`, Homebrew, npm, nvm, bun, volta and others). For any other folder, set it in Settings > General.
- `jq`, only for the speech bubbles. Recent macOS versions include it; otherwise `brew install jq`.

## Install
### Download
1. Get [PixelDesk.zip](https://github.com/rebel-byungchul/pixeldesk/releases/latest/download/PixelDesk.zip), unzip it and move PixelDesk to the Applications folder.
2. The app is not notarized by Apple, so macOS blocks it the first time. Open it once, then choose **Open Anyway** in System Settings > Privacy & Security. Or run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/PixelDesk.app
   ```
3. Turn on **Open at login** in Settings > General if you want it to start by itself.

The file is built and tested by [GitHub Actions](.github/workflows/release.yml) from the source here. To update, quit PixelDesk and replace the app.

### Or build it yourself
This needs only the Command Line Tools (`xcode-select --install`), not Xcode.
```sh
git clone https://github.com/rebel-byungchul/pixeldesk.git
cd pixeldesk
./install.sh
```
This builds the app, puts it in `~/Applications` and starts it now and at every login. Run it again to update.

To uninstall, turn off every CLI under Show sessions in Settings, then:
```sh
launchctl bootout gui/$(id -u)/local.pixeldesk
rm -r ~/Library/LaunchAgents/local.pixeldesk.plist ~/Applications/PixelDesk.app # or /Applications/PixelDesk.app
```
Accounts you added keep their logins until you remove them in Settings.

## Use
Right-click the widget and choose **Settings…**, or open the app again while it is running.

![Settings](docs/settings.png)

- **General**: open at login, and where to show the widget: any connected monitor, or a small window you can drag. All pixels stay the same size, and the layout grows to fill the screen. If the chosen monitor is unplugged the widget hides, and it returns when you plug it back in. You can also dim the widget at night (it draws a dark layer; the monitor's backlight stays as it is) and get a macOS notification when a limit passes 80% or 95%, or resets after heavy use.
- **Widget**: 12-hour or 24-hour clock, and what each of the four status positions shows: CPU, memory, GPU, download, upload, disk space, disk read, disk write, swap, battery, heat level, time since restart, or nothing. Only what you choose is measured. **Demo mode** replaces account names, usage and project names with samples, for photos and videos.
- **Accounts**: add, remove, show or hide, rename and log in. Each account shows its status, its limits and, if a check failed, why. If they do not fit on one screen, the panel turns pages every 8 seconds.
- **Character**: when two or more Claude Code, Codex or agy sessions run at once, each gets its own character with its project name: pacing while it works, waving when it needs you, cheering when it is done. Your choice comes first and the others follow. Choose from Claude mascot, cat, dog, duck, slime, ghost, dinosaur or robot.

### Show your sessions
Turn on each CLI under Settings > Character > **Show sessions**. Accounts with a separate login are included.

| CLI | Hooks go in | What you see |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | working, waiting for you, done |
| Codex | `~/.codex/hooks.json` | the same, after you approve the hooks: run `codex`, type `/hooks` and approve the ones from PixelDesk |
| agy | `~/.gemini/config/hooks.json` | working and done; agy does not report when it waits for you |

Your other hooks and settings are kept, and a backup is saved next to each file. The name's color tells the CLI: orange for Claude Code, white for Codex, blue for agy.

![Characters](docs/characters.png)

The app is in Korean on Korean systems and in English otherwise.

### Accounts
- Click **+** in Settings > Accounts, choose the service, then one of two ways to log in. Both work the same for every service with a CLI:
  - **Use my terminal account**: shows the account the command is already logged in to, with no extra login. One per service.
  - **Log in to another account**: a login kept only in PixelDesk. Your terminal account does not change, and you can add as many as you like. Available for Claude, Codex and MiniMax; the others can keep only one login.
- DeepSeek has no CLI. Enter an API key instead; it is kept in your macOS Keychain and sent only to `api.deepseek.com`.
- For the services after agy, the login runs in a Terminal window, because some of them show a code or ask a question.
- Team accounts show the organization name and other accounts show the service name, such as `CLAUDE` or `CODEX`. If all organization names start with the same word, it is dropped (`Acme-North`, `Acme-South` → `NORTH`, `SOUTH`). Set **Name** in Settings to use a short name of your own (English letters and numbers).

### Continue a conversation in another account (beta)
When one account runs out, you can carry on with another. Turn it on in Settings > General, then right-click the widget > **Continue Conversation (Beta)**, pick a Claude Code conversation from the last 3 days and the account to use. A copy opens in Terminal; the original does not change.
- Works from Claude Code to another Claude account or to Codex, using `claude --resume` and Codex's own session import. Not from Codex to Claude.
- The whole conversation is sent to the chosen account, so check first if it belongs to another organization. A long one uses a noticeable part of that account's limit, because it is read again from the start.
- Nothing moves by itself. In Codex, only what was said carries over reliably; Claude's settings do not.
- Conversations continued in a separate Claude login are kept in that login's folder, and go to the Trash with it if you remove the account.

### What the screen means
| Sign | Meaning |
|---|---|
| `OK?` / `DONE!` / three dots | A session is waiting for you / finished (until clicked, or 10 minutes) / working. The project folder name follows. |
| `SERVER?` / `SERVER!` / dim `SERVER` | The same with two or more sessions, one character each. If there is no room for every name, those that need you come first. |
| `SSD` / `RD` / `WR` / `SWP` | Disk space used / disk read and write per second / swap used |
| `BAT` / `TMP` / `UP` | Battery (blue while plugged in) / heat level reported by macOS (`OK`, `WARM`, `HOT`, `MAX`), not degrees / time since restart |
| Blinking limit | It just passed 80% or 95% |
| Confetti | A limit you had used at least half of was reset |
| `LOGIN` / `NO CLI` / `ERR` | Log in from Settings / CLI not found / the check failed |
| `5H` / `WEEK` / `MONTH` (`MO`) | The limit's period. Services with several limits show the one used most; Settings lists the others. |
| `$12.34` | DeepSeek: your balance. Cursor company plans: what you spent this month, because they report no limit. |
| Dimmed value / `RESET` | Several checks in a row are missing (15 minutes for Claude) / the reset time has passed |

The mascot falls asleep when the CPU is idle and runs when it is above 80%.

## Where the numbers come from
Nothing here uses any tokens, and everything pauses while the widget is hidden or the screens are asleep. The app itself never reads your login tokens; it only runs the official CLIs. The one exception is the DeepSeek API key you enter yourself.

If an account's numbers stay the same, it is checked less and less often, down to a third as often (at most 15 minutes apart), and goes back to normal as soon as they change. Network speed is measured every 2 seconds, or every 6 while there is little traffic.

| Service | Source | Every |
|---|---|---|
| Claude | `claude -p /usage` | 3 min |
| Codex | `account/rateLimits/read` from `codex app-server` (weekly limit, or the longest one) | 3 min |
| agy | `agy usage --json` | 3 min |
| Grok | `x.ai/billing` from `grok agent stdio`, or `grok usage --json` | 6 min |
| Qwen | `qwencloud subscription tokenplan status` | 6 min |
| MiniMax | `mmx quota show` | 6 min |
| Muse | `muse usage --json` | 6 min |
| Copilot | `account.getQuota` from `copilot --headless` | 15 min |
| DeepSeek | `GET api.deepseek.com/user/balance` | 15 min |
| Cursor | The `/usage` screen of `cursor-agent`, opened in the background | 30 min |

Copilot, Grok, DeepSeek, Qwen, MiniMax and Muse are new and were tested with sample replies, not with paid accounts. If one shows `ERR`, please [open an issue](https://github.com/rebel-byungchul/pixeldesk/issues).

The hooks store only a session ID, its state and the project folder name (not the full path), on this Mac. They never store your conversation.

## Development
`./build.sh`, then `build/PixelDesk.app/Contents/MacOS/PixelDesk --snapshot out.png demo -demo claude:3,codex:1` draws one frame with sample data. Add `-size 1920x480` to see it on another monitor. Pushing a tag such as `v1.8` builds and publishes a release.

`./test.sh` runs the tests in a temporary folder, without touching your logins or settings. GitHub runs them on every push and pull request.

## License
[MIT](LICENSE). This is an unofficial project, not affiliated with any of the services it shows. Their names and logos belong to them.
