<p align="center">
  <img src="docs/icon.png" width="128" alt="Threepoint icon">
</p>

<h1 align="center">Threepoint</h1>

<p align="center">Three dots in your menu bar that show what your AI chats are doing.</p>

![Threepoint in the menu bar](docs/hero.png)

## What it does

Threepoint sits in the menu bar and keeps an eye on your AI coding chats. You can see at a glance whether something is still running, finished or waiting for you, without switching windows.

- **Thinking:** the dots glide by like on a conveyor belt.
- **Using a tool:** the dots rotate, like a small carousel.
- **Done, needs you, error, limit:** the dots settle into a shape of their own.
- **Needs you, error, limit:** the shape pops a few times with a soft sound, and again every five minutes until you react.
- **Click:** if a chat needs you, you land right in it. Otherwise you get your three most recent chats with short names.

![All states](docs/states.png)

![Menu](docs/menu.png)

## Works with

- [T3 Code](https://github.com/pingdotgg/t3code): read directly from its local database, nothing to set up.
- Claude Code in the terminal: turn on *Claude Code im Terminal erkennen* in the options (see below). Threepoint adds small hooks to `~/.claude/settings.json` and makes a backup first.
- Codex CLI: read from `~/.codex/sessions`.

## Install

1. Download `Threepoint.dmg` from [Releases](../../releases), open it and drag `Threepoint.app` to *Applications*.
2. The app is not notarized. On first launch, right-click it and choose **Open**.
3. Threepoint starts automatically when you log in. You can turn this off in the options (Option-click the icon).

Requires macOS 15 or later, Apple silicon or Intel.

## Updates

Threepoint checks GitHub for a new release at launch and once a day. If there is one, *Update auf … installieren* appears at the bottom of the menu. The old app goes to the Trash and the new one starts in the same place.

## Options

Option-click the dots for the options: *Claude Code im Terminal erkennen*, *Bei der Anmeldung starten*, *Nach Updates suchen*, *Threepoint beenden*. The app itself is in German. You can also open Threepoint again from *Applications* to get there.

## Privacy

Everything stays on your Mac. Threepoint makes no network requests. It reads the T3 Code database read-only and stores the state of terminal sessions in `~/Library/Application Support/Threepoint`.

## Build from source

```sh
./bauen.sh     # build, install locally and launch
./paket.sh     # universal build as build/Threepoint.zip and build/Threepoint.dmg
```

No Xcode project, just `swiftc` from the Command Line Tools.

## License

[MIT](LICENSE)
