import XCTest
@testable import Rise

final class EmailVerificationCodeTests: XCTestCase {
    func testCodesInCommonEmailFormats() {
        let examples: [(String, String, String)] = [
            ("Your Anthropic login code", "The code is 042681. It expires in 10 minutes.", "042681"),
            ("Your verification code is 419361", "", "419361"),
            ("339302 is your Facebook confirmation code", "", "339302"),
            ("Your single-use code is below: 672184", "", "672184"),
            ("Apple Account Code: 923819", "", "923819"),
            ("Your one-time password", "Use this passcode to sign in. Your passcode is: “9021”", "9021"),
            ("Sign in to your account", "Enter 534921 to continue.", "534921"),
            ("Account notification", "Enter 239303 to verify your email address.", "239303"),
            ("Account notification", "Use 876549 as your verification code.", "876549"),
            ("Your code", "746223. Do not share this code with anyone.", "746223"),
            ("Verify your email", "029346 is valid for 15 minutes.", "029346"),
            ("Your security code:", "123-456", "123456"),
            ("Your confirmation code is 122 335", "", "122335"),
            ("Your verification code is 12 34 56", "", "123456"),
            ("Your verification code is 0 1 2 3 4 5", "", "012345"),
            ("Your passcode", "Passcode: 01 23 45 67", "01234567"),
            ("Your login code for Rise is aB2j9P", "", "aB2j9P"),
            ("Device verification", "Verification code: A12B-3CD4", "A12B-3CD4"),
            ("Your sign-in code", "Verification code: WQFYRX.", "WQFYRX"),
            ("Security alert", "G-039661 is your Google verification code", "039661"),
            ("Your security code: １２３４５６", "Security code: ١٢٣٤٥٦", "123456"),
            ("Kod weryfikacyjny to 72\u{200B}1849", "", "721849"),
            ("Votre code de vérification est : 410316.", "", "410316"),
            ("Bestätigungscode: 719265", "", "719265"),
            ("验证码为３２８０９１，请查收。", "", "328091"),
            ("認証コードは025024です。", "", "025024"),
            ("رمز التحقق: ٧١٥٤٣٢", "", "715432")
        ]
        for (subject, preview, expected) in examples {
            XCTAssertEqual(EmailVerificationCode.extract(subject: subject, preview: preview), expected, "\(subject) / \(preview)")
        }
    }

    func testOrdinaryNumbersAndAmbiguousCodesAreIgnored() {
        let examples = [
            ("Your order 239303 is ready", "Use code SAVE20 to get a discount."),
            ("Your code", "The code is SAVE20. The offer expires in 10 minutes."),
            ("Please verify your email", "https://example.com/verify?code=803515 is your link."),
            ("Use this link to sign in", "Your IP address is 192.168.12.34."),
            ("Your verification code expires in 10 minutes", "Order number: 903291."),
            ("Verification code: 2026-11-30", "Verification code: 12:34"),
            ("Verification code: PLEASE check your phone", ""),
            ("Security code: 1234567890123", ""),
            ("Verification code: 104145", "Verification code: 304621"),
            ("Verify your account", "219894 is your order number."),
            ("Verify your account", "500000 people trust our service."),
            ("Verify your account", "Verification code: 123456.example"),
            ("Re: Your verification code is 593801", "Thank you!\n> Your verification code is 502185"),
            ("Your sign-in link", "Hi. On Tuesday, Example wrote: Your sign-in code is 193840"),
            ("Memo", "Be sure to use 384991@example.com to sign in."),
            ("Your verification code is 12345678901", "")
        ]
        for (subject, preview) in examples {
            XCTAssertNil(EmailVerificationCode.extract(subject: subject, preview: preview), "\(subject) / \(preview)")
        }
    }
}
