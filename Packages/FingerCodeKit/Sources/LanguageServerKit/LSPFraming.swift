import Foundation

/// The wire format of the Language Server Protocol: each JSON message is preceded by a
/// `Content-Length` header and a blank line.
public struct LSPFraming: Sendable {
    private var buffer = Data()
    /// A message larger than this is not something a language server sends; the stream is dropped.
    static let maximumMessageSize = 64 * 1024 * 1024

    public init() {}

    public static func frame(_ body: Data) -> Data {
        var data = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }

    /// Adds bytes read from the server and returns every message that is now complete.
    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var messages: [Data] = []
        let separator = Data("\r\n\r\n".utf8)
        while let headerEnd = buffer.range(of: separator) {
            let header = String(decoding: buffer[buffer.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            guard let length = Self.contentLength(in: header), length <= Self.maximumMessageSize else {
                buffer.removeAll()
                break
            }
            let bodyStart = headerEnd.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { break }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            messages.append(Data(buffer[bodyStart..<bodyEnd]))
            buffer = Data(buffer[bodyEnd...])
        }
        return messages
    }

    static func contentLength(in header: String) -> Int? {
        for line in header.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}
