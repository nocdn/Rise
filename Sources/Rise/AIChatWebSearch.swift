import Foundation

/// Calls Exa's hosted, keyless search tool directly. Only the search query goes to Exa.
enum AIChatWebSearch {
    struct Result: Decodable {
        let title: String?
        let url: String
        let highlights: [String]?
    }

    static let limit = 8
    private static let endpoint = URL(string: "https://mcp.exa.ai/mcp?tools=web_search_advanced_exa")!
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    static func search(_ query: String) async throws -> [Result] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": [
                "name": "web_search_advanced_exa",
                "arguments": [
                    "query": query, "numResults": limit, "type": "lite",
                    "enableHighlights": true, "highlightsMaxCharacters": 360
                ]
            ]
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw unavailable }
        switch http.statusCode {
        case 200: return try results(from: data, eventStream: http.mimeType == "text/event-stream")
        case 429: throw AIChatToolFailure(message: "Exa’s free web search is rate limited. Try again later.")
        default: throw unavailable
        }
    }

    private struct Reply: Decodable {
        let id: Int?
        let result: ToolResult?
    }
    private struct ToolResult: Decodable {
        let isError: Bool?
        let content: [Content]
    }
    private struct Content: Decodable {
        let type: String
        let text: String?
    }
    private struct SearchResults: Decodable {
        let results: [Result]
    }

    static func results(from data: Data, eventStream: Bool) throws -> [Result] {
        let decoder = JSONDecoder()
        // The hosted endpoint sends one JSON-RPC response as a data event. Ignore stream
        // metadata and any notifications that don't match our request.
        let messages = eventStream ? String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            line.hasPrefix("data:") ? Data(line.dropFirst(5).utf8) : nil
        } : [data]
        for message in messages {
            guard let reply = try? decoder.decode(Reply.self, from: message), reply.id == 1 else { continue }
            guard let result = reply.result, result.isError != true else { throw unavailable }
            for content in result.content where content.type == "text" {
                guard let text = content.text, let search = try? decoder.decode(SearchResults.self, from: Data(text.utf8)) else { continue }
                return search.results
            }
        }
        throw unavailable
    }

    private static var unavailable: AIChatToolFailure {
        AIChatToolFailure(message: "Exa web search is unavailable right now. Try again later.")
    }
}
