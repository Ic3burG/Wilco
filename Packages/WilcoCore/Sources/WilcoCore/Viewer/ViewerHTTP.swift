import Foundation

/// One parsed request from a browser. Every field came off the network.
public struct ViewerRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    /// Header names are lowercased. A repeated header is rejected, never merged.
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

public enum ViewerParse: Equatable, Sendable {
    /// The buffer holds part of a request; read more bytes.
    case needMore
    /// A whole request. `consumed` is header bytes plus body bytes.
    case request(ViewerRequest, consumed: Int)
    /// Answer with this status and close.
    case reject(status: Int)
}

public enum ViewerRoute: Equatable, Sendable {
    case page, me, pair, stream, unpair
}

public struct ViewerRejection: Error, Equatable, Sendable {
    public var status: Int
    public init(status: Int) { self.status = status }
}

/// A small, bounded HTTP/1.1 reader and writer for the browser viewer. It works
/// on bytes, takes no more than it needs, and treats every byte as hostile.
public enum ViewerHTTP {
    public static let headerLimit = 8192
    public static let bodyLimit = 512
    public static let headerCountLimit = 64

    private static let cr: UInt8 = 0x0D
    private static let lf: UInt8 = 0x0A
    private static let space: UInt8 = 0x20
    private static let colon: UInt8 = 0x3A

    // MARK: Parsing

    public static func parse(_ buffer: Data) -> ViewerParse {
        // Work on a bounded copy: never scan more than the header limit.
        let window = Array(buffer.prefix(headerLimit))
        guard let end = terminatorEnd(in: window) else {
            return buffer.count > headerLimit ? .reject(status: 431) : .needMore
        }
        // `end` is the index just past the blank line; the header block is everything before its CRLF CRLF.
        let block = window[0..<(end - 4)]
        let lines = splitLines(block)
        guard let requestLine = lines.first else { return .reject(status: 400) }
        guard lines.count - 1 <= headerCountLimit else {
            // Still a framing problem worth a 400 if the first line is junk, otherwise too many headers.
            return parseRequestLine(requestLine) == nil ? .reject(status: 400) : .reject(status: 431)
        }
        guard let (method, path) = parseRequestLine(requestLine) else { return .reject(status: 400) }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let (name, value) = parseHeader(line) else { return .reject(status: 400) }
            if headers[name] != nil { return .reject(status: 400) }
            headers[name] = value
        }

        if headers["transfer-encoding"] != nil { return .reject(status: 400) }

        var bodyLength = 0
        if let raw = headers["content-length"] {
            guard !raw.isEmpty, raw.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else {
                return .reject(status: 400)
            }
            // Anything longer than 9 digits is far over the limit and could overflow Int.
            guard raw.utf8.count <= 9, let value = Int(raw) else { return .reject(status: 413) }
            guard value <= bodyLimit else { return .reject(status: 413) }
            bodyLength = value
            if method != "POST" && value != 0 { return .reject(status: 400) }
        } else if method == "POST" {
            return .reject(status: 411)
        }

        let total = end + bodyLength
        guard buffer.count >= total else { return .needMore }
        let start = buffer.startIndex + end
        let body = Data(buffer[start..<(start + bodyLength)])
        return .request(ViewerRequest(method: method, path: path, headers: headers, body: body), consumed: total)
    }

    /// Index just past the first CRLF CRLF, or nil.
    private static func terminatorEnd(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        var i = 0
        while i + 3 < bytes.count {
            if bytes[i] == cr, bytes[i + 1] == lf, bytes[i + 2] == cr, bytes[i + 3] == lf { return i + 4 }
            i += 1
        }
        return nil
    }

    /// Splits on CRLF. A line holding any other control byte is rejected later by its own parser.
    private static func splitLines(_ block: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
        var lines: [ArraySlice<UInt8>] = []
        var lineStart = block.startIndex
        var i = block.startIndex
        while i < block.endIndex {
            if block[i] == cr, i + 1 < block.endIndex, block[i + 1] == lf {
                lines.append(block[lineStart..<i])
                i += 2
                lineStart = i
            } else {
                i += 1
            }
        }
        lines.append(block[lineStart..<block.endIndex])
        return lines
    }

    private static func isControl(_ byte: UInt8) -> Bool { byte < 0x20 || byte == 0x7F }

    private static func parseRequestLine(_ line: ArraySlice<UInt8>) -> (String, String)? {
        // ASCII only, no control bytes.
        guard !line.contains(where: { isControl($0) || $0 >= 0x80 }) else { return nil }
        let parts = line.split(separator: space, maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let method = parts[0], target = parts[1], version = parts[2]
        guard !method.isEmpty, method.count <= 16, method.allSatisfy({ $0 >= 0x41 && $0 <= 0x5A }) else { return nil }
        guard target.first == 0x2F else { return nil }
        guard version.elementsEqual("HTTP/1.1".utf8) else { return nil }
        return (String(decoding: method, as: UTF8.self), String(decoding: target, as: UTF8.self))
    }

    private static func isTokenByte(_ b: UInt8) -> Bool {
        switch b {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: return true
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E: return true
        default: return false
        }
    }

    private static func parseHeader(_ line: ArraySlice<UInt8>) -> (String, String)? {
        guard !line.contains(where: { isControl($0) }) else { return nil }
        guard let split = line.firstIndex(of: colon) else { return nil }
        let nameBytes = line[line.startIndex..<split]
        guard !nameBytes.isEmpty, nameBytes.allSatisfy(isTokenByte) else { return nil }
        var value = line[(split + 1)..<line.endIndex]
        while value.first == space { value = value.dropFirst() }
        while value.last == space { value = value.dropLast() }
        // Strict UTF-8: invalid sequences reject the request rather than becoming U+FFFD.
        guard let text = String(data: Data(value), encoding: .utf8) else { return nil }
        let name = String(decoding: nameBytes, as: UTF8.self).lowercased()
        return (name, text)
    }

    // MARK: Routing

    public static func route(
        _ request: ViewerRequest, allowedHosts: Set<String>, origins: Set<String>
    ) -> Result<ViewerRoute, ViewerRejection> {
        let route: ViewerRoute
        let method: String
        switch request.path {
        case "/": route = .page; method = "GET"
        case "/me": route = .me; method = "GET"
        case "/stream": route = .stream; method = "GET"
        case "/pair": route = .pair; method = "POST"
        case "/unpair": route = .unpair; method = "POST"
        default: return .failure(ViewerRejection(status: 404))
        }
        guard request.method == method else { return .failure(ViewerRejection(status: 405)) }
        guard let host = request.headers["host"], allowedHosts.contains(host.lowercased()) else {
            return .failure(ViewerRejection(status: 421))
        }
        if method == "POST" {
            guard let origin = request.headers["origin"], origins.contains(origin.lowercased()) else {
                return .failure(ViewerRejection(status: 403))
            }
        }
        return .success(route)
    }

    /// The `wilco_viewer` cookie value, if present and non-empty.
    public static func token(from request: ViewerRequest) -> String? {
        guard let cookie = request.headers["cookie"] else { return nil }
        for pair in cookie.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            guard trimmed[trimmed.startIndex..<eq] == "wilco_viewer" else { continue }
            let value = trimmed[trimmed.index(after: eq)...]
            return value.isEmpty ? nil : String(value)
        }
        return nil
    }

    // MARK: Responses

    private static func statusText(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 421: "Misdirected Request"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        default: "Error"
        }
    }

    /// Header text must never carry a line break from a caller's string.
    private static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }))
    }

    private static let commonHeaders = [
        "Cache-Control: no-store",
        "X-Content-Type-Options: nosniff",
        "Referrer-Policy: no-referrer",
    ]

    public static func response(
        status: Int, contentType: String? = nil, extraHeaders: [(String, String)] = [], body: Data = Data()
    ) -> Data {
        var head = "HTTP/1.1 \(status) \(statusText(status))\r\n"
        if let contentType { head += "Content-Type: \(clean(contentType))\r\n" }
        for (name, value) in extraHeaders { head += "\(clean(name)): \(clean(value))\r\n" }
        for line in commonHeaders { head += line + "\r\n" }
        head += "Connection: close\r\n"
        head += "Content-Length: \(body.count)\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// The head of the event stream. No `Content-Length`, no `Connection: close`.
    public static func streamHead() -> Data {
        var head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
        for line in commonHeaders { head += line + "\r\n" }
        head += "\r\nretry: 3000\n\n"
        return Data(head.utf8)
    }

    /// Sent to a viewer the operator removed, just before its stream closes,
    /// so the page can say why rather than show "reconnecting".
    public static func removedEvent() -> Data {
        Data("event: removed\ndata: {}\n\n".utf8)
    }
}
