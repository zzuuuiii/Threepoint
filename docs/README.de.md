<p align="right"><a href="../README.md">English</a> | Deutsch</p>

<p align="center">
  <img src="../images/icon.png" width="128" alt="Symbol von Threepoint">
</p>

<h1 align="center">Threepoint</h1>

<p align="center">
  Drei Punkte in der Menüleiste zeigen,<br>
  was deine KI-Chats gerade machen.
</p>

<p align="center">
  <a href="https://github.com/zzuuuiii/Threepoint/releases/latest/download/Threepoint.dmg"><b>Threepoint laden</b></a> (DMG, macOS 15 oder neuer, Apple-Chip und Intel)
</p>

<p align="center">
  <img src="../images/hero.png" width="720" alt="Threepoint in der Menüleiste">
</p>

## Was es macht

Threepoint sitzt in der Menüleiste und beobachtet deine KI-Chats. So siehst du ohne Fensterwechsel, ob einer noch arbeitet, fertig ist oder auf dich wartet.

- Denkt nach: Ein Licht wandert durch die Punkte. Benutzt ein Werkzeug: Die Punkte drehen sich wie ein Karussell. Fertig: Die Punkte werden zu einem.
- „Wartet auf dich“, Fehler und Limit haben je ein eigenes Zeichen. Das Symbol ploppt ein paar Mal auf und dann alle fünf Minuten wieder, bis du reagierst.
- Kurze Töne für „Fertig“, „Wartet auf dich“ und „Fehler oder Limit“. Abschalten unter *Einstellungen → Töne*.
- Klick: Ist genau ein Chat aktiv, öffnet er sich gleich, sonst erscheint das Menü mit deinen Chats und ihrem Stand. Ein Rechtsklick zeigt immer das Menü.

![Alle Zustände](../images/states.png)

![Menü](../images/menu.png)

## Funktioniert mit

- [T3 Code](https://github.com/pingdotgg/t3code) mit allen Anbietern: direkt aus der lokalen Datenbank gelesen, nichts einzurichten.
- Claude Code überall (Terminal, VS Code, Claude-App): aus den Sitzungsprotokollen von Claude Code gelesen, nichts einzurichten. Damit Threepoint auch sieht, wann es auf eine Erlaubnis wartet, schalte *Einstellungen → Claude Code: auch Rückfragen erkennen* ein. Threepoint trägt dann kleine Hooks in `~/.claude/settings.json` ein und legt vorher eine Sicherung an.
- Agenten im Terminal, aus ihren Sitzungsdateien gelesen, nichts einzurichten: Codex (Terminal und App), Gemini CLI, Antigravity, Qwen Code, OpenCode, GitHub Copilot CLI, Cursor CLI, Droid, Goose.
- Chat-Apps: Gemini, ChatGPT, Claude, Perplexity, Copilot, Grok, Le Chat, DeepSeek. Threepoint sieht den Stopp-Knopf, solange eine Antwort entsteht. Das braucht die Freigabe unter *Datenschutz & Sicherheit → Bedienungshilfen*; macOS fragt beim Start danach, wenn eine dieser Apps installiert ist.

## Installieren

1. `Threepoint.dmg` laden und Threepoint in den Ordner „Programme“ ziehen.
2. Threepoint öffnen. Weil es nicht bei Apple beglaubigt ist, blockiert macOS den ersten Start. Dann unter Systemeinstellungen > Datenschutz & Sicherheit auf „Trotzdem öffnen“ klicken.
3. Threepoint startet bei der Anmeldung von selbst. Abschalten unter *Einstellungen → Bei der Anmeldung starten*.

Threepoint spricht Deutsch und Englisch und folgt der Systemsprache. Beim Start und einmal am Tag sucht es nach einer neuen Version und bietet sie im Menü an; *Nach Updates suchen …* macht dasselbe von Hand. Installiert werden nur Updates mit gültiger Signatur.

## Datenschutz

Nichts verlässt deinen Mac außer der Update-Suche bei GitHub. Threepoint liest die Datenbank von T3 Code und die Sitzungsdateien der Agenten nur und legt den Stand der Terminal-Sitzungen in `~/Library/Application Support/Threepoint` ab.

## Selbst bauen

```sh
./build.sh                # bauen und in /Applications installieren
./build.sh --no-install   # nur bauen, erzeugt auch Threepoint.dmg
```

Dafür reichen die Command Line Tools. Das App-Symbol wird vorher mit `scripts/icon.sh` aus `Resources/Symbol.icon` übersetzt (braucht Xcode 26 oder neuer). Veröffentlichte Versionen werden auf GitHub gebaut (`.github/workflows/release.yml`), danach signiert `./sign.sh <tag>` das Update.

## Lizenz

MIT

Threepoint ist ein unabhängiges Projekt und gehört zu keiner der Firmen, mit deren Produkten es arbeitet. Alle Produktnamen sind Marken ihrer jeweiligen Inhaber.
