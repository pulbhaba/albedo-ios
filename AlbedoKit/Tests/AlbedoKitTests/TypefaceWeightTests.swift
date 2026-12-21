@testable import AlbedoKit
import Testing

struct TypefaceWeightTests {
    @Test(arguments: [
        (TypefaceWeight.regular, TypefaceWeight.semibold), (.medium, .semibold),
        (.semibold, .bold), (.bold, .bold)
    ])
    func boldTextStepsUpOneNamedWeight(weight: TypefaceWeight, expected: TypefaceWeight) {
        #expect(weight.withBoldText == expected)
    }

    @Test func boldTextNeverMakesTextLighter() {
        for weight in TypefaceWeight.allCases {
            #expect(weight.withBoldText.rawValue >= weight.rawValue)
            #expect(weight.withBoldText.rawValue > weight.rawValue || weight == .bold)
        }
    }

    @Test(arguments: [
        (100, TypefaceWeight.regular), (400, .regular), (500, .medium), (600, .semibold),
        (700, .bold), (800, .bold), (900, .bold)
    ])
    func picksTheNearestBundledWeight(value: Int, expected: TypefaceWeight) {
        #expect(TypefaceWeight(nearest: value) == expected)
    }

    @Test func namesMatchTheBundledFaces() {
        #expect(TypefaceWeight.allCases.map(\.styleName) == ["Regular", "Medium", "SemiBold", "Bold"])
    }
}
