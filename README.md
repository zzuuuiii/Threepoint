<p align="center">
  <img src="docs/icon.png" width="128" alt="Threepoint icon">
</p>

<h1 align="center">Threepoint</h1>

<p align="center">Three dots in your menu bar that show what your AI chats are doing.</p>

![Threepoint in the menu bar](docs/hero.png)

## What it does

Threepoint sits in the menu bar and watches your AI coding chats, so you can see whether one is still running, finished or waiting for you without switching windows.

- Thinking: a light swings through the dots. Using a tool: the dots turn like a carousel. Done: the dots merge into one.
- Needs you, error and limit each get their own shape. The icon pops a few times and again every five minutes until you react.
- Short sounds for *done*, *needs you* and *error or limit*. They can be turned off under *Settings → Sounds*.
- Click: if exactly one chat is active it opens right away, otherwise you get the menu with your chats and their status. Right-click always shows the menu.

![All states](docs/states.png)

![Menu](docs/menu.png)

## Works with

- [T3 Code](https://github.com/pingdotgg/t3code), with every provider it runs: read directly from its local database, nothing to set up.
- Claude Code everywhere (terminal, VS Code, the Claude app): read from Claude Code's own session logs, nothing to set up. To also see when it waits for a permission, turn on *Settings → Claude Code: also detect questions*; Threepoint adds small hooks to `~/.claude/settings.json` and makes a backup first.
- Command-line agents, read from their session files, nothing to set up: Codex (CLI and app), Gemini CLI, Antigravity, Qwen Code, OpenCode, GitHub Copilot CLI, Cursor CLI, Droid, Goose.
- Chat apps: Gemini, ChatGPT, Claude, Perplexity, Copilot, Grok, Le Chat, DeepSeek. Threepoint sees the stop button while an answer is being written. This needs access under *Privacy & Security → Accessibility*; macOS asks for it at launch when one of these apps is installed.

## Install

1. Download `Threepoint.dmg` from [Releases](../../releases), open it and drag `Threepoint.app` to *Applications*.
2. The app is not notarized, so macOS blocks the first launch. Open *System Settings → Privacy & Security*, scroll down and click **Open Anyway**.
3. Threepoint starts automatically when you log in. You can turn this off under *Settings → Open at Login*.

Requires macOS 15 or later, Apple silicon or Intel. The app is in German and English, following the system language.

## Updates

Threepoint checks for a new release at launch and once a day; *Check for Updates…* in the menu does it by hand. The old app goes to the Trash and the new one starts in the same place. Updates are only installed if they carry a valid signature.

## Privacy

Nothing leaves your Mac except the update check against GitHub. Threepoint reads the T3 Code database and the agents' session files read-only and stores the state of terminal sessions in `~/Library/Application Support/Threepoint`.

## Build from source

```sh
./bauen.sh     # build, install locally and launch
./paket.sh     # universal build as build/Threepoint.zip and build/Threepoint.dmg
```

No Xcode project, just `swiftc` from the Command Line Tools. The app icon is compiled from `Ressourcen/Symbol.icon` with `werkzeug/symbol.sh` (needs Xcode 26 or later); the result is checked in.

Releases are built by GitHub Actions when a `v*` tag is pushed. Afterwards `./signieren.sh <tag>` signs `Threepoint.zip` with the key in the local keychain and uploads the signature; only then do installed apps offer the update.

## License

[MIT](LICENSE)

Threepoint is an independent project and is not affiliated with or endorsed by any of the companies whose products it works with. All product names are trademarks of their respective owners.
