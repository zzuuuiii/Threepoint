import AppKit

/// Wer hinter einem Chat steckt. Der Name steht im Tooltip; gleiche Anbieter aus T3 und aus eigenen Dateien
/// werden zusammengelegt, damit ein Chat nicht doppelt zählt.
enum Anbieter: Hashable {
    case claude, codex, gemini, cursor, opencode, copilot, kiro, pi, grok, goose
    case andere(name: String)

    /// T3 speichert pro Lauf die Instanz-ID (z. B. "claude-proxy"). Entscheidend ist ihr Treiber
    /// aus settings.json und bei ACP-Agenten die agentId.
    static func zu(treiber: String, agent: String? = nil) -> Anbieter {
        switch treiber {
        case "claudeAgent": return .claude
        case "codex": return .codex
        case "cursor": return .cursor
        case "opencode": return .opencode
        case "grok": return .grok
        case "kiro": return .kiro
        case "pi": return .pi
        case "muse": return .andere(name: "Muse Code")
        case "fx": return .andere(name: "fx")
        case "antigravity": return .andere(name: "Antigravity")
        case "acpRegistry":
            let k = (agent ?? "").lowercased()
            if k.hasPrefix("gemini") { return .gemini }
            if k.contains("copilot") { return .copilot }
            if k.hasPrefix("goose") { return .goose }
            if k.hasPrefix("claude") { return .claude }
            if k.hasPrefix("codex") { return .codex }
            if k.hasPrefix("cursor") { return .cursor }
            if k.hasPrefix("opencode") { return .opencode }
            if k.hasPrefix("kiro") { return .kiro }
            if k.hasPrefix("pi") { return .pi }
            if k.hasPrefix("grok") { return .grok }
            // Weitere Agenten aus der ACP-Registry (Devin, Cline, Amp, Droid …): Name lesbar machen
            let name = (agent ?? "ACP").split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            return .andere(name: name)
        default:
            // Unbekannter Treiber: am Namen erkennen
            let k = treiber.lowercased()
            if k.contains("claude") { return .claude }
            if k.contains("codex") { return .codex }
            if k.contains("gemini") { return .gemini }
            return .andere(name: treiber)
        }
    }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .cursor: "Cursor"
        case .opencode: "OpenCode"
        case .copilot: "Copilot"
        case .kiro: "Kiro"
        case .pi: "Pi"
        case .grok: "Grok"
        case .goose: "Goose"
        case .andere(let n): n
        }
    }
}
