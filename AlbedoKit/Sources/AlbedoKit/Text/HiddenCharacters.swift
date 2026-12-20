import Foundation

/// The novels service's shared rule for hidden characters in validated text
/// (takedown reasons, genre names): control, format, surrogate and
/// private-use code points and line or paragraph separators are refused.
/// Code points the device's Unicode data calls unassigned (Cn) are not
/// refused and count as visible: older iOS versions do not know newer
/// characters such as recent emoji, and the service is the stricter gate.
/// A zero-width joiner (U+200D) or non-joiner (U+200C) at index `i` is
/// accepted only when `i > 0` and
///
/// - the character before it is a virama (canonical combining class 9);
/// - it is a ZWJ after a ZWNJ that follows a virama; or
/// - the characters before and after it both exist and are visible.
///
/// Works on Unicode scalars, as the service does, never on grapheme clusters.
public enum HiddenCharacters {
    static let joiner: Unicode.Scalar = "\u{200D}"
    static let nonJoiner: Unicode.Scalar = "\u{200C}"

    /// The 65 Unicode 15 code points with canonical combining class 9, as an
    /// explicit list so the rule does not change with the device's Unicode data.
    static let viramas: Set<UInt32> = [
        0x094D, 0x09CD, 0x0A4D, 0x0ACD, 0x0B4D, 0x0BCD, 0x0C4D, 0x0CCD, 0x0D3B,
        0x0D3C, 0x0D4D, 0x0DCA, 0x0E3A, 0x0EBA, 0x0F84, 0x1039, 0x103A, 0x1714,
        0x1715, 0x1734, 0x17D2, 0x1A60, 0x1B44, 0x1BAA, 0x1BAB, 0x1BF2, 0x1BF3,
        0x2D7F, 0xA806, 0xA82C, 0xA8C4, 0xA953, 0xA9C0, 0xAAF6, 0xABED, 0x10A3F,
        0x11046, 0x11070, 0x1107F, 0x110B9, 0x11133, 0x11134, 0x111C0, 0x11235, 0x112EA,
        0x1134D, 0x11442, 0x114C2, 0x115BF, 0x1163F, 0x116B6, 0x1172B, 0x11839, 0x1193D,
        0x1193E, 0x119E0, 0x11A34, 0x11A47, 0x11A99, 0x11C3F, 0x11D44, 0x11D45, 0x11D97,
        0x11F41, 0x11F42
    ]

    /// Characters outside the C and Z categories that draw nothing.
    static let fillers: Set<UInt32> = [0x034F, 0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0]

    /// Whether `text` has a hidden character the service refuses; `allowed`
    /// lists characters a field accepts anyway (line breaks and tabs in a reason).
    public static func contains(_ text: String, allowed: Set<Unicode.Scalar> = []) -> Bool {
        let scalars = Array(text.unicodeScalars)
        return scalars.indices.contains { index in
            let scalar = scalars[index]
            return isHidden(scalar) && !allowed.contains(scalar) && !isJoining(scalars, index)
        }
    }

    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    static func isJoining(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        let scalar = scalars[index]
        guard scalar == joiner || scalar == nonJoiner, index > 0 else { return false }
        let previous = scalars[index - 1]
        if viramas.contains(previous.value) { return true }
        if scalar == joiner, previous == nonJoiner, index >= 2, viramas.contains(scalars[index - 2].value) {
            return true
        }
        return isVisible(scalars, index - 1) && isVisible(scalars, index + 1)
    }

    static func isVariationSelector(_ scalar: Unicode.Scalar) -> Bool {
        let code = scalar.value
        return (0xFE00...0xFE0F).contains(code) || (0xE0100...0xE01EF).contains(code)
            || (0x180B...0x180D).contains(code) || code == 0x180F
    }

    /// Whether the scalar draws something: not whitespace, not hidden, not a
    /// separator, not a filler (unassigned code points count as visible); a variation selector only right after a
    /// visible character that is not a selector.
    static func isVisible(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        guard scalars.indices.contains(index) else { return false }
        let scalar = scalars[index]
        if AdminRules.isServiceWhitespace(scalar) || isHidden(scalar) || fillers.contains(scalar.value) { return false }
        switch scalar.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: return false
        default: break
        }
        if isVariationSelector(scalar) {
            return index > 0 && !isVariationSelector(scalars[index - 1]) && isVisible(scalars, index - 1)
        }
        return true
    }
}
