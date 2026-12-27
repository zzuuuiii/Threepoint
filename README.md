<p align="right">English | <a href="docs/README.de.md">Deutsch</a></p>

<p align="center">
  <img src="images/icon.png" width="128" alt="Threepoint icon">
</p>

<h1 align="center">Threepoint</h1>

<p align="center">
  Three dots in your menu bar that show<br>
  what your AI chats are doing.
</p>

<p align="center">
  <a href="https://github.com/zzuuuiii/Threepoint/releases/latest/download/Threepoint.dmg"><b>Download Threepoint</b></a> (DMG, macOS 15 or later, Apple silicon and Intel)
</p>

<p align="center">
  <img src="images/hero.png" width="720" alt="Threepoint in the menu bar">
</p>

## What it does

Threepoint sits in the menu bar and watches your AI coding chats, so you can see whether one is still running, finished or waiting for you without switching windows.

- Thinking: a light swings through the dots. Using a tool: the dots turn like a carousel. Done: the dots merge into one.
- Needs you, error and limit each get their own shape. The icon pops a few times and again every five minutes until you react.
- Short sounds for *done*, *needs you* and *error or limit*. They can be turned off under *Settings → Sounds*.
- Click: if exactly one chat is active it opens right away, otherwise you get the menu with your chats and their status. Right-click always shows the menu.

![All states](images/states.png)

![Menu](images/menu.png)

## Works with

- [T3 Code](https://github.com/pingdotgg/t3code), with every provider it runs: read directly from its local database, nothing to set up.
- Claude Code everywhere (terminal, VS Code, the Claude app): read from Claude Code's own session logs, nothing to set up. To also see when it waits for a permission, turn on *Settings → Claude Code: also detect questions*; Threepoint adds small hooks to `~/.claude/settings.json` and makes a backup first.
- Command-line agents, read from their session files, nothing to set up: Codex (CLI and app), Gemini CLI, Antigravity, Qwen Code, OpenCode, GitHub Copilot CLI, Cursor CLI, Droid, Goose.
- Chat apps: Gemini, ChatGPT, Claude, Perplexity, Copilot, Grok, Le Chat, DeepSeek. Threepoint sees the stop button while an answer is being written. This needs access under *Privacy & Security → Accessibility*; macOS asks for it at launch when one of these apps is installed.

## Installing

1. Download `Threepoint.dmg` and drag Threepoint into the Applications folder.
2. Open Threepoint. Because it is not notarized by Apple, macOS blocks the first launch. Then click “Open Anyway” under System Settings > Privacy & Security.
3. Threepoint starts at login by itself. You can turn that off under *Settings → Open at Login*.

Threepoint speaks English and German and follows the system language. It looks for a new version at launch and once a day and offers it in the menu; *Check for Updates…* does the same by hand. Only updates with a valid signature are installed.

## Privacy

Nothing leaves your Mac except the update check against GitHub. Threepoint reads the T3 Code database and the agents' session files read-only and stores the state of terminal sessions in `~/Library/Application Support/Threepoint`.

## Building

```sh
./build.sh                # build and install into /Applications
./build.sh --no-install   # build only, also creates Threepoint.dmg
```

Needs only the Command Line Tools. The app icon is compiled beforehand from `Resources/Symbol.icon` with `scripts/icon.sh` (needs Xcode 26 or later). Releases are built on GitHub (`.github/workflows/release.yml`), then `./sign.sh <tag>` signs the update.

## License

MIT

Threepoint is an independent project and is not affiliated with or endorsed by any of the companies whose products it works with. All product names are trademarks of their respective owners.
