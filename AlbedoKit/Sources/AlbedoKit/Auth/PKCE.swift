/// A PKCE code verifier and its `S256` challenge (RFC 7636).
public struct PKCE: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public static let challengeMethod = "S256"

    /// 43 characters of base64url from 32 random bytes.
    public let verifier: String
    /// `BASE64URL(SHA256(ASCII(verifier)))`.
    public let challenge: String

    public var description: String { "PKCE(<redacted>)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    public init(verifier: String) {
        self.verifier = verifier
        challenge = Base64URL.encode(SHA256.hash(Array(verifier.utf8)))
    }

    /// A new verifier from `generator`. The default generator is the system's
    /// cryptographically secure one (`SecRandomCopyBytes`/`arc4random` on Apple
    /// platforms, `getrandom` on Linux).
    public static func generate<Generator: RandomNumberGenerator>(using generator: inout Generator) -> PKCE {
        PKCE(verifier: randomToken(byteCount: 32, using: &generator))
    }

    public static func generate() -> PKCE {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    /// Base64url of `byteCount` random bytes, for verifiers and `state` values.
    public static func randomToken<Generator: RandomNumberGenerator>(
        byteCount: Int,
        using generator: inout Generator
    ) -> String {
        let bytes = (0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(bytes)
    }
}
