import Foundation

/// A question the address bar answers itself: a word's definition or synonyms, or how old someone
/// is. Parsed alike on the Mac and iPhone; the Mac reads definitions from its dictionary, the iPhone
/// from WordNet, and both ask Wikidata for ages.

public enum AddressQuickAnswer: Hashable, Sendable {
    case definition(String)
    case synonyms(String)
    case age(String)

    public init?(_ query: String) {
        let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!"))
        let patterns: [(String, String, (String) -> Self)] = [
            ("define ", "", Self.definition), ("definition of ", "", Self.definition),
            ("meaning of ", "", Self.definition), ("", " meaning in english", Self.definition),
            ("", " meaning", Self.definition), ("", " definition", Self.definition),
            ("synonym for ", "", Self.synonyms), ("synonyms for ", "", Self.synonyms),
            ("synonym of ", "", Self.synonyms), ("synonyms of ", "", Self.synonyms),
            ("", " synonym", Self.synonyms), ("", " synonyms", Self.synonyms),
            ("how old is ", "", Self.age), ("", " age", Self.age)
        ]
        for (prefix, suffix, makeAnswer) in patterns {
            guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { continue }
            var subject = String(text.dropFirst(prefix.count).dropLast(suffix.count))
            if suffix == " age", subject.hasSuffix("'s") || subject.hasSuffix("’s") { subject.removeLast(2) }
            subject = subject.trimmingCharacters(in: .whitespaces)
            let answer = makeAnswer(subject)
            let wordLimit: Int
            if case .age = answer { wordLimit = 6 } else { wordLimit = 4 }
            let words = subject.split(separator: " ")
            guard !words.isEmpty, words.count <= wordLimit, subject.count <= 80,
                  subject.allSatisfy({ $0.isLetter || " -’'.".contains($0) }) else { return nil }
            self = answer
            return
        }
        return nil
    }

    private struct Search: Decodable {
        struct Item: Decodable { let id: String; let label: String }
        let search: [Item]
    }

    /// "45 years old", for the Mac's answer.
    public static func age(of name: String) async throws -> String? {
        try await ageInYears(of: name).map { "\($0) years old" }
    }
    /// How old a living person of exactly that name is, from Wikidata: nil unless one person has
    /// it, with an English Wikipedia article and one sourced birth date.
    public static func ageInYears(of name: String) async throws -> Int? {
        let data = try await wikidata(["action": "wbsearchentities", "search": name, "language": "en", "limit": "12"])
        let items = try JSONDecoder().decode(Search.self, from: data).search
        let ids = items.filter { $0.label.lowercased() == name }.map(\.id)
        guard !ids.isEmpty, !Task.isCancelled else { return nil }
        let details = try await wikidata(["action": "wbgetentities", "ids": ids.joined(separator: "|"),
                                          "props": "claims|sitelinks", "sitefilter": "enwiki"])
        return try years(in: details)
    }

    private static let session = URLSession(configuration: .ephemeral)

    private static func wikidata(_ parameters: [String: String]) async throws -> Data {
        var url = URLComponents()
        url.scheme = "https"; url.host = "www.wikidata.org"; url.path = "/w/api.php"
        url.queryItems = parameters.merging(["format": "json", "maxlag": "5"]) { first, _ in first }
            .sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let address = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: address, timeoutInterval: 3)
        request.setValue("Rise (https://github.com/nocdn/Rise) Address Quick Answers", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    public static func ageAnswer(in data: Data, today: Date = .now) throws -> String? {
        try years(in: data, today: today).map { "\($0) years old" }
    }
    public static func years(in data: Data, today: Date = .now) throws -> Int? {
        typealias Object = [String: Any]
        guard let response = try JSONSerialization.jsonObject(with: data) as? Object,
              let entities = response["entities"] as? [String: Object] else { return nil }

        func statements(_ property: String, in claims: Object) -> [Object] {
            (claims[property] as? [Object] ?? []).filter { ($0["rank"] as? String) != "deprecated" }
        }
        func value(_ statement: Object) -> Object? {
            let snak = statement["mainsnak"] as? Object
            return (snak?["datavalue"] as? Object)?["value"] as? Object
        }
        let people = entities.values.compactMap { entity -> Object? in
            guard (entity["sitelinks"] as? Object)?["enwiki"] != nil, let claims = entity["claims"] as? Object,
                  statements("P31", in: claims).contains(where: { value($0)?["id"] as? String == "Q5" }) else { return nil }
            return claims
        }
        guard people.count == 1, let person = people.first, statements("P570", in: person).isEmpty else { return nil }
        let birthDates = statements("P569", in: person)
        let preferred = birthDates.filter { $0["rank"] as? String == "preferred" }
        let dates = preferred.isEmpty ? birthDates : preferred
        let times = dates.compactMap { statement -> String? in
            guard let date = value(statement), date["precision"] as? Int == 11,
                  (date["calendarmodel"] as? String)?.hasSuffix("/Q1985727") == true else { return nil }
            return date["time"] as? String
        }
        guard let time = times.first, times.count == dates.count, Set(times).count == 1,
              dates.contains(where: { ($0["references"] as? [Object])?.isEmpty == false }) else { return nil }
        return age(born: time, today: today)
    }

    private static func age(born time: String, today: Date) -> Int? {
        guard time.range(of: #"^\+\d{4}-\d{2}-\d{2}T"#, options: .regularExpression) != nil else { return nil }
        let parts = time.dropFirst().prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let birthday = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: birthday), calendar.dateComponents([.year, .month, .day], from: date) == birthday,
              !(date > today), let age = calendar.dateComponents([.year], from: date, to: today).year, (0...125).contains(age) else { return nil }
        return age
    }
}
