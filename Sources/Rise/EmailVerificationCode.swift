import Foundation

/// Finds a code in the text Gmail exposes in its list. An explicit verification label takes
/// precedence over nearby instructions, and equally plausible different codes are ambiguous.
enum EmailVerificationCode {
    private static let label = #"""
    (?:(?:one[\s-]*time|single[\s-]*use)\s+(?:(?:verification|security|login)\s+)?(?:password|passcode|code|pin)
    |(?:verification|security|authentication|activation|confirmation|validation|access|sign[\s-]*in|log[\s-]*in|(?:password\s+)?reset|2fa|mfa|two[\s-]*factor)\s+(?:passcode|code|pin)
    |(?:otp|otc)(?:\s+(?:code|password))?|passcode|apple\s+(?:id|account)\s+code
    |code\s+(?:de\s+(?:vérification|sécurité|connexion|confirmation|validation|d['’]authentification)|à\s+usage\s+unique)
    |c[oó]digo\s+(?:de\s+(?:verificaci[oó]n|verifica[çc][ãa]o|seguridad|segurança|confirmaci[oó]n|confirma[çc][ãa]o|acceso|acesso|autenticaci[oó]n|autentica[çc][ãa]o)|(?:de\s+)?un\s+solo\s+uso)
    |codice\s+(?:di\s+(?:verifica|sicurezza|accesso|conferma)|monouso)
    |(?:bestätigungs|verifizierungs|sicherheits|anmelde|einmal)[ -]?code
    |(?:verificatie|bevestigings|beveiligings|inlog)[ -]?code
    |kod\s+(?:weryfikacyjny|jednorazowy|bezpieczeństwa|potwierdzający|logowania|aktywacyjny)
    |код\s+(?:подтверждения|проверки|безопасности|входа|підтвердження|перевірки|безпеки)|одноразовый\s+код|одноразовий\s+код
    |验证码|驗證碼|动态码|動態碼|認証コード|確認コード|ワンタイム(?:パスワード|コード)|인증\s*코드|رمز\s+(?:التحقق|الأمان|التأكيد))
    """#
    private static let digits = #"(?:[0-9]{3}[\x20-][0-9]{3}|[0-9]{4}[\x20-][0-9]{4}|[0-9]{2}(?:[\x20-][0-9]{2}){2,3}|[0-9](?:[\x20-][0-9]){3,7})"#
    private static let value = #"(\#(digits)|(?:[a-z0-9]{2,5}(?:-[a-z0-9]{2,5}){1,2}|g-[0-9]{6}|[a-z0-9]{4,12}))(?![\p{Latin}\p{N}_@/\x23%+-]|\.[\p{Latin}0-9]|[,:][0-9])"#
    private static let opening = #"[\s"'“”‘’«»【「(\[]*"#
    private static let leadingBoundary = #"(?<![\p{L}\p{N}_@/\x23%+-])"#
    private static let closing = #"[\s"'“”‘’«»】」)\]]*"#
    private static let assignment = #"(?:\s+for\s+[\p{L}][\p{L}\x20&.'’-]{0,48}?(?=\s+is\b|\s*[:=]))?\s*(?:(?:(?:is|est|es|é|ist|è|to|jest)\b|[为是為は는은])\s*)?(?:(?:below|as\s+follows)\s*(?=[:\n]))?[:=—-]?"#
    private static let brand = #"(?:(?-i:[\p{Lu}][\p{L}\p{N}&.'’-]{0,24})[\s-]+){0,3}?(?:account\s+)?"#
    private static let purpose = #"\b(?:verif(?:y|ication)|authenticat(?:e|ion)|(?:sign|log)[\s-]*in|two[\s-]*factor|(?:confirm|activate|secure|reset)(?:\s+\w+){0,3}\s+(?:email|account|identity|password|device|number))\b"#

    private static let signal = regex(#"\b\#(label)\b|\#(purpose)"#, expanded: true)
    private static let labelled = [
        regex(#"(?<![a-z0-9_])\#(label)(?![a-z_])\#(assignment)\#(opening)\#(value)"#, expanded: true),
        regex(#"\#(leadingBoundary)\#(value)\#(closing)\s+(?:(?:is|as|est|es|é|ist|to|jest)\s+)?(?:(?:your|the|a|votre|tu|su|seu|dein|ihr|twój)\s+\#(brand))?\#(label)(?![a-z_])"#, expanded: true)
    ]
    private static let instructed = regex(#"\b(?:enter|use|type|input|paste)\s+\#(opening)\#(value)\#(closing)\s+to\s+\#(purpose)"#)
    private static let contextual = [
        regex(#"\b(?:(?:your|the)\s+(?:code|pin)|(?:code|pin)(?=\s*[:=]))\#(assignment)\#(opening)\#(value)"#),
        regex(#"\b(?:enter|use|type|input|paste)\s+\#(opening)\#(value)"#)
    ]
    private static let leading = regex(#"^\#(opening)\#(value)(?=\#(closing)(?:[.!?,;…。、]|$|is\s+(?:your|valid|the)\b|(?:enter|use|expires?)\b|this\s+code\b|(?:do not|never)\s+share\b|to\s+\#(purpose)))"#)
    private static let codeMention = regex(#"\b(?:your|the|this)\s+(?:code|pin)\b"#)
    private static let privateCode = regex(#"\b(?:do not share|never share|expires? in|valid for\s+\d+\s+(?:min|sec))"#)
    private static let promotion = regex(#"\b(?:promo(?:tional)?|discount|coupon|offer|gift card|voucher|redeem)\b"#)
    private static let otherValue = regex(#"^\#(closing)(?:(?:is\s+)?(?:your\s+)?(?:order|invoice|tracking|reference|receipt|coupon|promo|discount|postal|zip)\b|(?:minutes?|hours?|days?|seconds?|attempts?|USD|GBP|EUR|dollars?|pounds?)\b)"#)
    private static let date = regex(#"^(?:[12][0-9]{3}[- ][01][0-9](?:[- ][0-3][0-9])?|[0-3][0-9]-[01][0-9]-[12][0-9]{3})$"#)
    private static let endOfValue = regex(#"^\#(closing)(?:[.!?,;]|\n|$)"#)
    private static let link = regex(#"(?:[a-z][a-z0-9+.-]*://|www\.)[^\s<>]+|[\w.+-]+@[\w.-]+\.[a-z]{2,}"#)
    private static let quoted = regex(#"(?:^|\n)\s*>|(?:\bOn\s+[^\r\n]{1,160}?\s+wrote:)|[-]{2,}\s*(?:original|forwarded)\s+message"#)
    private static let replySubject = regex(#"^\s*(?:re|fwd?|aw|wg|sv|odp|przekaż|tr)\s*:"#)

    static func extract(subject: String, preview: String) -> String? {
        let subject = normalized(subject)
        let subjectText = first(replySubject, in: subject) == nil ? subject : ""
        let body = normalized(preview)
        let previewText = first(quoted, in: body).map { String((body as NSString).substring(to: $0.range.location)) } ?? body
        let fields = [subjectText, previewText]
        let explicit = Set(fields.flatMap { codes(in: $0, using: labelled, allowLetters: true) })
        if !explicit.isEmpty { return explicit.count == 1 ? explicit.first : nil }

        let direct = Set(fields.flatMap { codes(in: $0, using: [instructed]) })
        if !direct.isEmpty { return direct.count == 1 ? direct.first : nil }

        let context = subjectText+" "+previewText
        let canBePrivateCode = first(privateCode, in: context) != nil && first(promotion, in: context) == nil
        let subjectSignals = first(signal, in: subjectText) != nil || (canBePrivateCode && first(codeMention, in: subjectText) != nil)
        let previewSignals = first(signal, in: previewText) != nil || (canBePrivateCode && first(codeMention, in: previewText) != nil)
        guard subjectSignals || previewSignals else { return nil }
        var possible = fields.flatMap { codes(in: $0, using: contextual) }
        if subjectSignals { possible += codes(in: previewText, using: [leading]) }
        if previewSignals { possible += codes(in: subjectText, using: [leading]) }
        let unique = Set(possible)
        return unique.count == 1 ? unique.first : nil
    }

    private static func codes(in text: String, using patterns: [NSRegularExpression], allowLetters: Bool = false) -> [String] {
        let source = text as NSString
        return patterns.flatMap { pattern in
            pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap { match in
                let range = match.range(at: 1)
                let value = source.substring(with: range)
                let after = source.substring(from: NSMaxRange(range))
                guard first(otherValue, in: after) == nil, first(date, in: value) == nil else { return nil }
                let joined = value.filter { $0 != " " && $0 != "-" }
                guard (4...12).contains(joined.count) else { return nil }
                if joined.allSatisfy(\.isNumber) { return joined.count <= 10 ? joined : nil }
                if value.prefix(2).uppercased() == "G-", joined.count == 7, joined.dropFirst().allSatisfy(\.isNumber) { return String(joined.dropFirst()) }
                if joined.contains(where: \.isNumber) { return value }
                // Letter-only codes need an uppercase value set apart from the sentence.
                let before = source.substring(to: range.location).trimmingCharacters(in: .whitespacesAndNewlines)
                guard allowLetters, joined.count >= 5, value == value.uppercased(),
                      before.last.map(":=([«“\"".contains) == true, first(endOfValue, in: after) != nil else { return nil }
                return value
            }
        }
    }

    private static func normalized(_ text: String) -> String {
        let text = String(text.prefix(4096)).folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let scalars = text.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
            if scalar.properties.generalCategory == .format || scalar.value == 0x034F { return nil }
            if scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue { return Unicode.Scalar(48+Int(value)) }
            if scalar.value == 0x202F || scalar.value == 0x00A0 || scalar.value == 0x2009 || scalar == "\t" { return " " }
            if (0x2010...0x2013).contains(scalar.value) || scalar.value == 0x2212 { return "-" }
            return scalar
        }
        let plain = String(String.UnicodeScalarView(scalars))
        return link.stringByReplacingMatches(in: plain, range: NSRange(plain.startIndex..., in: plain), withTemplate: " [link] ")
    }

    private static func regex(_ pattern: String, expanded: Bool = false) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: expanded ? [.caseInsensitive, .allowCommentsAndWhitespace] : .caseInsensitive)
    }

    private static func first(_ pattern: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }
}
