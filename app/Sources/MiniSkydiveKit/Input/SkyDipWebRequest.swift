import Foundation

/// Constructed only by the committed command grammar. No raw URL input
/// reaches Launch Services. Web searches use one reviewed query parameter.
public struct SkyDipWebRequest: Equatable, Sendable {
    public let url: URL
    public let query: String?

    public static func supports(_ bundle: String) -> Bool {
        SkyDipCommand.browsers.contains(bundle)
    }

    private init(_ url: URL, query: String? = nil) {
        self.url = url
        self.query = query
    }

    static func parse(_ phrase: String) -> SkyDipCommand? {
        let lower = phrase.lowercased()
        guard !lower.contains(" then "), !lower.hasPrefix("google chrome") else { return nil }
        for prefix in ["search the web for ", "search online for ", "search google for ", "google "] where lower.hasPrefix(prefix) {
            let text = String(phrase.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            let words = text.lowercased().split { !$0.isLetter }.joined(separator: " ")
            guard !text.isEmpty, text.count <= 200, !text.contains("://"), !text.contains("@"),
                  !text.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }),
                  !["password", "passcode", "token", "private key", "secret", "api key", "access key", "login code"]
                    .contains(where: words.contains),
                  let encoded = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                  let url = URL(string: "https://www.google.com/search?q=" + encoded)
            else { return .blocked("Try a short search without links, addresses or private details.") }
            return .web(Self(url, query: text))
        }
        for prefix in ["open ", "visit ", "go to ", "take me to "] where lower.hasPrefix(prefix) {
            let literal = String(lower.dropFirst(prefix.count))
            guard literal.contains(".") || literal.contains(" dot ") || literal.contains("://") else { return nil }
            var name = literal.replacingOccurrences(of: " dot ", with: ".")
            // A sentence boundary in a longer request is not a hostname.
            if name.contains(" "), let first = name.split(separator: " ").first,
               !first.contains("."), !first.contains("://") { return nil }
            if name.hasPrefix("https://") { name.removeFirst(8) }
            if name.hasSuffix("/") { name.removeLast() }
            guard !name.isEmpty, name.utf8.count <= 253,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
                  let page = SkyDipMailLink(label: "", raw: "https://" + name + "/"), page.host == name,
                  ![".test", ".invalid", ".localhost", ".lan", ".onion"].contains(where: name.hasSuffix)
            else { return .blocked("Give just the site name, like “open example.org”.") }
            return .web(Self(page.url))
        }
        return nil
    }

    /// Require the requested destination. A title, spinner, permission page
    /// or redirection to a different host does not verify a navigation.
    func matches(_ document: String) -> Bool {
        guard document.utf8.count <= 8192,
              let parts = URLComponents(string: document), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              let reported = parts.host?.lowercased(), let requested = url.host,
              parts.fragment == nil else { return false }
        if let query {
            guard reported == requested, parts.percentEncodedPath == "/search",
                  let items = parts.percentEncodedQueryItems else { return false }
            let values = items.filter { $0.name == "q" }
            guard values.count == 1, let value = values.first?.value else { return false }
            return value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding == query
        }
        return (reported == requested || reported == "www." + requested) &&
            ["", "/"].contains(parts.percentEncodedPath) && parts.query == nil
    }
}
