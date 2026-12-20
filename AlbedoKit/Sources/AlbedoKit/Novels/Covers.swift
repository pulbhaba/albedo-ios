import Foundation

/// Where a novel's cover comes from.
public enum CoverSource: Equatable, Sendable {
    /// An image URL that needs no token: an uploaded cover on the novels
    /// service (`/covers/...`) or an external `https` URL.
    case image(URL)
    /// No usable image: draw the generated cover.
    case generated
}

public enum Covers {
    /// Characters allowed in each part of `/covers/{novelId}/{sha256}.{ext}`.
    private static let pathPart = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"
    )
    private static let extensions: Set<String> = ["jpg", "jpeg", "png", "webp"]

    /// The image to show: an uploaded cover wins, then an external `coverUrl`
    /// (`https` only: release builds block cleartext, and a writer's link must
    /// not make readers' devices fetch arbitrary `http` hosts); otherwise the
    /// generated cover.
    public static func source(
        coverImageUrl: String?,
        coverUrl: String?,
        novelsBaseURL: URL
    ) -> CoverSource {
        if let uploaded = uploadedURL(coverImageUrl, novelsBaseURL: novelsBaseURL) {
            return .image(uploaded)
        }
        if let external = externalURL(coverUrl) {
            return .image(external)
        }
        return .generated
    }

    public static func source(for novel: Novel, novelsBaseURL: URL) -> CoverSource {
        source(coverImageUrl: novel.coverImageUrl, coverUrl: novel.coverUrl, novelsBaseURL: novelsBaseURL)
    }

    /// The uploaded cover's URL on the novels service (never with the web's
    /// `/api` prefix), or `nil` when the path is not a service cover path.
    static func uploadedURL(_ path: String?, novelsBaseURL: URL) -> URL? {
        guard let path, isCoverPath(path) else { return nil }
        return novelsBaseURL.appending(apiPath: path)
    }

    static func isCoverPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0].isEmpty, parts[1] == "covers" else { return false }
        let file = parts[3].split(separator: ".", omittingEmptySubsequences: false)
        guard file.count == 2, extensions.contains(String(file[1])) else { return false }
        return [parts[2], file[0]].allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { pathPart.contains($0) }
        }
    }

    /// Only absolute `https` URLs with a host are used.
    public static func externalURL(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        return components.url
    }
}

/// The cover drawn for a novel without an image (or whose image fails): a
/// gradient whose hue follows the novel, with the title's initials. Same
/// hue and initials as the web app's `coverFallback`.
public struct GeneratedCover: Equatable, Sendable {
    /// Hue of the top colour, 0–359; the bottom colour is 40 degrees on.
    public let hue: Int
    /// Up to two initials from the title, `?` when it has none.
    public let initials: String

    public init(id: String, title: String) {
        hue = Self.hash("\(id):\(title)") % 360
        let initials = title
            .split { $0.isWhitespace }
            .compactMap(Self.initial(of:))
            .prefix(2)
            .joined()
            .uppercased()
        self.initials = initials.isEmpty ? "?" : initials
    }

    public var secondHue: Int {
        (hue + 40) % 360
    }

    /// `hashString` from the web app: `hash * 31 + code unit` over UTF-16,
    /// wrapped to 32 bits, then made non-negative.
    static func hash(_ value: String) -> Int {
        var hash: Int32 = 0
        for unit in value.utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        return hash == Int32.min ? Int(Int32.max) + 1 : Int(abs(hash))
    }

    /// The first letter or digit of a word in any script, skipping punctuation.
    static func initial(of word: Substring) -> String? {
        word.first { character in
            !character.unicodeScalars.allSatisfy { scalar in
                CharacterSet.punctuationCharacters.contains(scalar)
                    || CharacterSet.symbols.contains(scalar)
            }
        }.map(String.init)
    }
}
