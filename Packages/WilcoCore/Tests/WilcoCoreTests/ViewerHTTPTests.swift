import Foundation
import Testing
@testable import WilcoCore

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("Viewer HTTP") struct ViewerHTTPTests {
    private func bytes(_ text: String) -> Data { Data(text.utf8) }
    private let hosts: Set<String> = ["show.local:8443", "10.0.0.5:8443"]
    private let origins: Set<String> = ["https://show.local:8443", "https://10.0.0.5:8443"]

    private func request(_ method: String, _ path: String, host: String? = "show.local:8443",
                         origin: String? = nil) -> ViewerRequest {
        var headers: [String: String] = [:]
        if let host { headers["host"] = host }
        if let origin { headers["origin"] = origin }
        return ViewerRequest(method: method, path: path, headers: headers, body: Data())
    }

    private func status(_ data: Data) -> Int? {
        if case .reject(let status) = ViewerHTTP.parse(data) { return status }
        return nil
    }

    @Test func parsesGetWithHeaders() {
        let raw = bytes("GET / HTTP/1.1\r\nHost: a:1\r\n\r\n")
        guard case .request(let req, let consumed) = ViewerHTTP.parse(raw) else {
            Issue.record("expected request"); return
        }
        #expect(req.method == "GET")
        #expect(req.path == "/")
        #expect(req.headers["host"] == "a:1")
        #expect(consumed == raw.count)
    }

    @Test func consumedCountsBodyAndLeavesTrailingBytes() {
        let head = "POST /pair HTTP/1.1\r\nHost: a:1\r\nContent-Length: 4\r\n\r\n"
        let raw = bytes(head + "1234" + "GET")
        guard case .request(let req, let consumed) = ViewerHTTP.parse(raw) else {
            Issue.record("expected request"); return
        }
        #expect(req.body == bytes("1234"))
        #expect(consumed == head.utf8.count + 4)
    }

    @Test func waitsForMore() {
        #expect(ViewerHTTP.parse(bytes("GET / HTTP/1.1\r\nHost: a")) == .needMore)
        #expect(ViewerHTTP.parse(Data()) == .needMore)
        let partial = bytes("POST /pair HTTP/1.1\r\nHost: a:1\r\nContent-Length: 10\r\n\r\n1234")
        #expect(ViewerHTTP.parse(partial) == .needMore)
    }

    @Test func rejectsOversizedHeaders() {
        let raw = bytes("GET / HTTP/1.1\r\nX: ") + Data(repeating: 0x61, count: 8193 - 19)
        #expect(raw.count == 8193)
        #expect(status(raw) == 431)
        // A terminator that sits past the limit is also too large.
        let late = bytes("GET / HTTP/1.1\r\nX: ") + Data(repeating: 0x61, count: 8200) + bytes("\r\n\r\n")
        #expect(status(late) == 431)
    }

    @Test func rejectsBodyOverLimit() {
        #expect(status(bytes("POST /pair HTTP/1.1\r\nHost: a\r\nContent-Length: 513\r\n\r\n")) == 413)
        #expect(status(bytes("POST /pair HTTP/1.1\r\nHost: a\r\nContent-Length: 99999999999999999999999\r\n\r\n")) == 413)
        #expect(ViewerHTTP.parse(bytes("POST /pair HTTP/1.1\r\nHost: a\r\nContent-Length: 512\r\n\r\n")) == .needMore)
    }

    @Test func rejectsBodyOnGetAndChunked() {
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\n\r\nx")) == 400)
        #expect(status(bytes("POST /pair HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n")) == 400)
        #expect(status(bytes("POST /pair HTTP/1.1\r\nHost: a\r\n\r\n")) == 411)
    }

    @Test func rejectsBadContentLength() {
        for value in ["-1", "+1", "1 2", "", "0x10", "1e2", "٣"] {
            #expect(status(bytes("POST /pair HTTP/1.1\r\nHost: a\r\nContent-Length: \(value)\r\n\r\n")) == 400,
                    "value \(value)")
        }
    }

    @Test func rejectsRepeatedHeaderAndTooMany() {
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\r\nhost: b\r\n\r\n")) == 400)
        var many = "GET / HTTP/1.1\r\n"
        for i in 0..<65 { many += "X-\(i): v\r\n" }
        many += "\r\n"
        #expect(status(bytes(many)) == 431)
        var ok = "GET / HTTP/1.1\r\n"
        for i in 0..<64 { ok += "X-\(i): v\r\n" }
        ok += "\r\n"
        if case .request = ViewerHTTP.parse(bytes(ok)) {} else { Issue.record("64 headers should parse") }
    }

    @Test func rejectsBadRequestLine() {
        #expect(status(bytes("GET /\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/2\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.0\r\n\r\n")) == 400)
        #expect(status(bytes("GET /a\0b HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(bytes("GET /a\u{7F} HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(bytes("GET /a\u{01} HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(bytes("GET /é HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(Data("GET /".utf8) + Data([0xFF, 0xFE]) + Data(" HTTP/1.1\r\n\r\n".utf8)) == 400)
        #expect(status(bytes("GET x HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(bytes("GET  / HTTP/1.1\r\n\r\n")) == 400)
        #expect(status(bytes("get / HTTP/1.1\r\n\r\n")) == 400)
    }

    @Test func rejectsBadHeaderLines() {
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\0b\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\u{0B}b\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\tb\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\u{7F}\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nHost: a\nX: b\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nNoColon\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\n: v\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\n Folded: v\r\n\r\n")) == 400)
        #expect(status(bytes("GET / HTTP/1.1\r\nBad Name: v\r\n\r\n")) == 400)
        #expect(status(Data("GET / HTTP/1.1\r\nX: ".utf8) + Data([0xC3, 0x28]) + Data("\r\n\r\n".utf8)) == 400)
    }

    @Test func trimsHeaderValues() {
        guard case .request(let req, _) = ViewerHTTP.parse(bytes("GET / HTTP/1.1\r\nHost:   a:1  \r\n\r\n")) else {
            Issue.record("expected request"); return
        }
        #expect(req.headers["host"] == "a:1")
    }

    @Test func routes() throws {
        #expect(try ViewerHTTP.route(request("GET", "/"), allowedHosts: hosts, origins: origins).get() == .page)
        #expect(try ViewerHTTP.route(request("GET", "/me"), allowedHosts: hosts, origins: origins).get() == .me)
        #expect(try ViewerHTTP.route(request("GET", "/stream"), allowedHosts: hosts, origins: origins).get() == .stream)
        let post = request("POST", "/pair", origin: "https://show.local:8443")
        #expect(try ViewerHTTP.route(post, allowedHosts: hosts, origins: origins).get() == .pair)
        let unpair = request("POST", "/unpair", host: "SHOW.local:8443", origin: "https://10.0.0.5:8443")
        #expect(try ViewerHTTP.route(unpair, allowedHosts: hosts, origins: origins).get() == .unpair)
    }

    @Test func routeRejections() {
        func fail(_ req: ViewerRequest) -> Int? {
            if case .failure(let rejection) = ViewerHTTP.route(req, allowedHosts: hosts, origins: origins) {
                return rejection.status
            }
            return nil
        }
        #expect(fail(request("GET", "/x")) == 404)
        #expect(fail(request("GET", "/me?x=1")) == 404)
        #expect(fail(request("GET", "/x", host: "evil.example:8443")) == 404)
        #expect(fail(request("PUT", "/")) == 405)
        #expect(fail(request("POST", "/")) == 405)
        #expect(fail(request("GET", "/pair")) == 405)
        #expect(fail(request("GET", "/", host: "evil.example:8443")) == 421)
        #expect(fail(request("GET", "/", host: nil)) == 421)
        #expect(fail(request("POST", "/pair", host: "evil.example:8443", origin: "https://evil.example")) == 421)
        #expect(fail(request("POST", "/pair", origin: "https://evil.example")) == 403)
        #expect(fail(request("POST", "/pair")) == 403)
        #expect(fail(request("POST", "/pair", origin: "null")) == 403)
    }

    @Test func readsTokenFromCookie() {
        var req = request("GET", "/me")
        req.headers["cookie"] = "a=b; wilco_viewer=XYZ"
        #expect(ViewerHTTP.token(from: req) == "XYZ")
        req.headers["cookie"] = "wilco_viewer=ABC;x=y"
        #expect(ViewerHTTP.token(from: req) == "ABC")
        req.headers["cookie"] = "xwilco_viewer=no; wilco_viewer="
        #expect(ViewerHTTP.token(from: req) == nil)
        req.headers["cookie"] = nil
        #expect(ViewerHTTP.token(from: req) == nil)
    }

    @Test func responsesCarrySafetyHeadersAndNoCORS() {
        let text = String(decoding: ViewerHTTP.response(status: 204), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 204 No Content\r\n"))
        #expect(text.contains("Cache-Control: no-store\r\n"))
        #expect(text.contains("X-Content-Type-Options: nosniff\r\n"))
        #expect(text.contains("Referrer-Policy: no-referrer\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(text.contains("Content-Length: 0\r\n"))
        #expect(text.hasSuffix("\r\n\r\n"))
        #expect(!text.contains("Access-Control"))
        #expect(!text.contains("Strict-Transport"))
    }

    @Test func responseCarriesBodyTypeAndExtraHeaders() {
        let data = ViewerHTTP.response(status: 200, contentType: "text/html; charset=utf-8",
                                       extraHeaders: [("Set-Cookie", "a=b\r\nX: y")], body: bytes("hi"))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("Content-Type: text/html; charset=utf-8\r\n"))
        #expect(text.contains("Content-Length: 2\r\n"))
        #expect(text.contains("Set-Cookie: a=bX: y\r\n"))
        #expect(text.hasSuffix("\r\n\r\nhi"))
    }

    @Test func statusTexts() {
        let expected: [Int: String] = [
            200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
            404: "Not Found", 405: "Method Not Allowed", 411: "Length Required", 413: "Content Too Large",
            421: "Misdirected Request", 429: "Too Many Requests", 431: "Request Header Fields Too Large",
        ]
        for (code, name) in expected {
            let text = String(decoding: ViewerHTTP.response(status: code), as: UTF8.self)
            #expect(text.hasPrefix("HTTP/1.1 \(code) \(name)\r\n"))
        }
    }

    @Test func streamHeadOpensEventStream() {
        let text = String(decoding: ViewerHTTP.streamHead(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Type: text/event-stream\r\n"))
        #expect(text.contains("Cache-Control: no-store\r\n"))
        #expect(text.contains("X-Content-Type-Options: nosniff\r\n"))
        #expect(text.contains("Referrer-Policy: no-referrer\r\n"))
        #expect(!text.contains("Content-Length"))
        #expect(!text.contains("Connection"))
        #expect(!text.contains("Access-Control"))
        #expect(text.hasSuffix("\r\n\r\nretry: 3000\n\n"))
    }

    @Test func survivesRandomBytes() {
        var rng = SplitMix64(state: 0xC0FFEE)
        let seeds = ["GET / HTTP/1.1\r\nHost: a\r\n\r\n", "POST /pair HTTP/1.1\r\nContent-Length: 4\r\n\r\n"]
        for i in 0..<2000 {
            let count = Int.random(in: 0...9000, using: &rng)
            var buffer = Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &rng) })
            // Half the buffers start like a real request so the parser gets past line one.
            if i % 2 == 0 { buffer = Data(seeds[i / 2 % 2].utf8) + buffer }
            if case .request(let req, let consumed) = ViewerHTTP.parse(buffer) {
                #expect(req.headers.count <= ViewerHTTP.headerCountLimit)
                #expect(req.body.count <= ViewerHTTP.bodyLimit)
                #expect(consumed <= buffer.count)
                #expect(consumed - req.body.count <= ViewerHTTP.headerLimit)
            }
        }
    }
}
