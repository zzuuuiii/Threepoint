<p align="center">
  <img src="docs/icon.png" width="128" alt="Threepoint icon">
</p>

<h1 align="center">Threepoint</h1>

<p align="center">Three dots in your menu bar that show what your AI chats are doing.</p>

![Threepoint in the menu bar](docs/hero.png)

## What it does

Threepoint sits in the menu bar and keeps an eye on your AI coding chats. You can see at a glance whether something is still running, finished or waiting for you, without switching windows.

- **Thinking:** a soft light swings through the dots.
- **Using a tool:** the dots turn like a small carousel.
- **Done:** the dots merge into one, like liquid.
- **Needs you, error, limit:** the dots settle into a shape of their own. *Needs you* taps its badge, *error* gives a short shake.
- **Needs you, error, limit:** the shape pops a few times, and again every five minutes until you react.
- **Sounds:** one for *needs you*, one for *done*, one for *error or limit*. Pick them or turn them off under *Töne* in the menu.
- **Click:** if a chat needs you, or only one chat is running, you land right in it. Otherwise you pick from your chats.
- **Right-click:** always the list of chats, plus *keep the Mac awake while a chat works*, the sounds and *Nach Updates suchen*.

![All states](docs/states.png)

![Menu](docs/menu.png)

## Works with

- [T3 Code](https://github.com/pingdotgg/t3code), with every provider it runs: read directly from its local database, nothing to set up.
- Claude Code everywhere (terminal, VS Code, the Claude app): read from Claude Code's own session logs, nothing to set up. To also see when it waits for a permission, click *Claude Code im Terminal erkennen* in the menu; Threepoint adds small hooks to `~/.claude/settings.json` and makes a backup first.
- Command-line agents, read from their session files, nothing to set up: Codex (CLI and app), Gemini CLI, Antigravity, Qwen Code, OpenCode, GitHub Copilot CLI, Cursor CLI, Droid, Goose.
- Chat apps: Gemini, ChatGPT, Claude, Perplexity, Copilot, Grok, Le Chat, DeepSeek. Threepoint sees the stop button while an answer is being written. This needs access under *Privacy & Security → Accessibility*; macOS asks for it at launch when one of these apps is installed.

## Install

1. Download `Threepoint.dmg` from [Releases](../../releases), open it and drag `Threepoint.app` to *Applications*.
2. The app is not notarized. On first launch, right-click it and choose **Open**.
3. Threepoint starts automatically when you log in. You can turn this off in the options (Option-click the icon).

Requires macOS 15 or later, Apple silicon or Intel.

## Updates

Threepoint checks GitHub for a new release at launch and once a day. The right-click menu always has *Nach Updates suchen* at the bottom; if there is an update, it says *Update auf … installieren* instead. The old app goes to the Trash and the new one starts in the same place.

## Options

Option-click the dots for the options: *Claude Code im Terminal erkennen*, *Chat-Apps erkennen*, *Bei der Anmeldung starten*, *Nach Updates suchen*, *Threepoint beenden*. The app itself is in German. You can also open Threepoint again from *Applications* to get there.

## Privacy

Everything stays on your Mac. The only network request is the update check against GitHub. Threepoint reads the T3 Code database and the agents' session files read-only and stores the state of terminal sessions in `~/Library/Application Support/Threepoint`.

## Build from source

```sh
./bauen.sh     # build, install locally and launch
./paket.sh     # universal build as build/Threepoint.zip and build/Threepoint.dmg
```

No Xcode project, just `swiftc` from the Command Line Tools.

## License

[MIT](LICENSE)
