import Foundation

/// Match installed speech or Vision language tags. Preserve the framework's
/// identifier and do not silently substitute an unrelated language or script.
public enum SkyDipLanguages {
    public static func match(_ preferred: Locale, among options: [String]) -> String? {
        guard let code = preferred.language.languageCode else { return nil }
        var fallback: String?
        for tag in options {
            let candidate = Locale(identifier: tag)
            guard candidate.language.languageCode == code else { continue }
            if let wanted = preferred.language.script, let available = candidate.language.script,
               wanted != available { continue }
            if candidate.region == preferred.region { return tag }
            if fallback == nil { fallback = tag }
        }
        return fallback
    }
}
