@testable import AlbedoKit
import Foundation
import Testing

struct PKCETests {
    @Test func sha256MatchesKnownDigests() {
        func hex(_ text: String) -> String {
            SHA256.hash(Array(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        #expect(hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Two blocks.
        #expect(
            hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    /// The challenge `openssl dgst -sha256 -binary | base64` (URL-safe, unpadded) gives.
    @Test func derivesTheS256ChallengeFromTheVerifier() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mJ92K9qkjeCvPLsk4wANgBUFwoGRHk")
        #expect(pkce.challenge == "Achka2scG8YcbBh3RlB6xXw3-pFCXl4Gzra9iWo_FHI")
        #expect(PKCE.challengeMethod == "S256")
    }

    @Test func generatesA43CharacterBase64URLVerifier() {
        let pkce = PKCE.generate()
        #expect(pkce.verifier.count == 43)
        #expect(pkce.verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(PKCE.generate().verifier != pkce.verifier)
    }

    @Test func base64URLRoundTrips() {
        let bytes: [UInt8] = [0xFB, 0xFF, 0xBF, 0x00, 0x01]
        let text = Base64URL.encode(bytes)
        #expect(!text.contains("+") && !text.contains("/") && !text.contains("="))
        #expect(Base64URL.decode(text) == Data(bytes))
    }
}
