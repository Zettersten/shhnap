import CShnappCore
import Foundation

enum CoreBridgeError: LocalizedError {
    case noResponse
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noResponse: "The Shnapp core returned no response."
        case .failed(let message): message
        }
    }
}

/// Synchronous wrappers over the .NET core. Call from a background task, not the main actor.
enum CoreBridge {
    private struct Status: Decodable {
        let ok: Bool
        let error: String?
    }

    private struct Payload<Value: Decodable>: Decodable {
        let value: Value
    }

    static func listSummaries(root: URL) throws -> [ShnappSummary] {
        let response = root.path(percentEncoded: false).withCString { shnapp_list_summaries($0) }
        return try decode([ShnappSummary].self, response)
    }

    static func openDocument(root: URL, id: UUID) throws -> ShnappDocument? {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_open_document(rootPath, $0) }
        }
        return try decode(ShnappDocument?.self, response)
    }

    /// Writes dates in whole milliseconds. JSONEncoder.shnapp formats the Double directly and truncates,
    /// so a creation time of .100 seconds reached Core as .099.
    private static let documentEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let milliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
            let whole = Date(timeIntervalSince1970: TimeInterval(milliseconds / 1000))
            let digits = String(milliseconds % 1000)
            let fraction = String(repeating: "0", count: 3 - digits.count) + digits
            let base = String(whole.formatted(.iso8601).dropLast())
            try container.encode(base + "." + fraction + "Z")
        }
        return encoder
    }()

    static func saveDocument(root: URL, document: ShnappDocument) throws {
        let json = try encode(document, using: documentEncoder)
        let response = root.path(percentEncoded: false).withCString { rootPath in
            json.withCString { shnapp_save_document(rootPath, $0) }
        }
        _ = try decode(Bool?.self, response)
    }

    static func deleteDocument(root: URL, id: UUID) throws {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_delete_document(rootPath, $0) }
        }
        _ = try decode(Bool?.self, response)
    }

    static func documentDirectory(root: URL, id: UUID) throws -> URL {
        let response = root.path(percentEncoded: false).withCString { rootPath in
            id.uuidString.withCString { shnapp_document_directory(rootPath, $0) }
        }
        return URL(fileURLWithPath: try decode(String.self, response), isDirectory: true)
    }

    static func encode<Value: Encodable>(_ value: Value, using encoder: JSONEncoder = .shnapp) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func decode<Value: Decodable>(
        _ type: Value.Type,
        _ response: UnsafeMutablePointer<CChar>?
    ) throws -> Value {
        guard let response else { throw CoreBridgeError.noResponse }
        defer { shnapp_string_free(response) }

        let data = Data(String(cString: response).utf8)
        let status = try JSONDecoder.shnapp.decode(Status.self, from: data)
        guard status.ok else {
            throw CoreBridgeError.failed(status.error ?? "Unknown core error.")
        }
        return try JSONDecoder.shnapp.decode(Payload<Value>.self, from: data).value
    }
}
