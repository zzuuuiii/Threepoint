import Foundation

/// German or English, following the system language (including the per-app language in System Settings);
/// any other language falls back to English
let german: Bool = {
    let b = Bundle.main
    if b.localizations.contains("de") { return b.preferredLocalizations.first == "de" }
    return Locale.preferredLanguages.first?.hasPrefix("de") ?? false
}()

func L(_ de: String, _ en: String) -> String { german ? de : en }
