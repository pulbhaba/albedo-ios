@testable import AlbedoKit
import Testing

struct HiddenCharactersTests {
    @Test(arguments: [
        "ශ්\u{200D}රී",                      // Sinhala: ZWJ after al-lakuna
        "क\u{094D}\u{200C}\u{200D}ष",        // Devanagari: ZWJ after ZWNJ after virama
        "क\u{094D}\u{200C}",                  // ZWNJ after a virama, at the end
        "👩\u{200D}🚀",                       // emoji ZWJ sequence
        "👨\u{200D}👩\u{200D}👧\u{200D}👦",   // longer emoji family
        "❤\u{FE0F}\u{200D}🔥",                // variation selector before the joiner
        "Plain text"
    ])
    func acceptsJoinersTheServiceAccepts(text: String) {
        #expect(!HiddenCharacters.contains(text))
    }

    @Test(arguments: [
        "\u{200D}ශ්රී",                       // leading ZWJ
        "\u{200C}text",                       // leading ZWNJ
        "සිත\u{200D}\u{200D}තර",            // doubled joiner, no virama
        "ab\u{200D}\u{200D}cd",               // doubled joiner between letters
        "ab\u{200D}\u{200C}cd",               // joiner then non-joiner
        "text\u{200D}",                       // trailing
        "Dora \u{200D}Writes",                // after a space
        "Do\u{202E}\u{200D}ra",               // next to a bidi override
        "a\u{200D}\u{3164}",                  // next to a filler
        "zero\u{200B}width",                  // ZWSP
        "bom\u{FEFF}",                        // byte-order mark
        "line\u{2028}sep"                     // line separator
    ])
    func refusesOtherHiddenCharacters(text: String) {
        #expect(HiddenCharacters.contains(text))
    }

    @Test func aDoubledJoinerAfterAViramaIsRefusedAtTheSecond() {
        // The first follows the virama; the second follows a joiner, not a visible character.
        #expect(HiddenCharacters.contains("ක්\u{200D}\u{200D}ෂ"))
    }

    @Test func unassignedCodePointsAreLeftToTheService() {
        // U+0378 is unassigned; newer emoji are unassigned on older iOS data.
        #expect(!HiddenCharacters.contains("pen\u{0378}name"))
        #expect(!HiddenCharacters.contains("a\u{200D}\u{0378}"))
        #expect(ModerationRules.nameProblem("pen\u{0378}name") == nil)
        #expect(AccountRules.hasDisallowedCharacter("pen\u{0378}name") == false)
        // Private use and surrogates stay refused.
        #expect(HiddenCharacters.contains("pen\u{E000}name"))
    }

    @Test func reasonsAllowLineBreaksAndTabs() {
        #expect(!HiddenCharacters.contains("a\nb\r\n\tc", allowed: ["\n", "\r", "\t"]))
        #expect(HiddenCharacters.contains("a\nb"))
    }

    @Test func theViramaListIsTheUnicode15Set() {
        #expect(HiddenCharacters.viramas.count == 65)
        #expect(HiddenCharacters.viramas.contains(0x0DCA))
        #expect(HiddenCharacters.viramas.contains(0x094D))
    }
}
