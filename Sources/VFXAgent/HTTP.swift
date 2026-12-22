import Foundation

/// The little bit of HTTP/1.1 the local web API needs: requests with a length or in chunks, several on one connection.
enum HTTP {
    struct Request {
        var method: String
        /// Without the part behind the question mark.
        var path: String
        var query: [String: String]
        /// Names in lower case.
        var headers: [String: String]
        var body: Data
        var keepAlive: Bool
    }

    /// Something is wrong with what arrived; the connection ends with this answer.
    struct Refusal: Error { let status: Int; let message: String }

    static let headLimit = 64 << 10
    static let bodyLimit = 64 << 20

    /// Puts requests together from the pieces that arrive.
    struct Reader {
        /// Asked as soon as the head of a request with a body is there: who isn't let in doesn't get to send anything large.
        var gate: ((Request) -> Refusal?)?
        private var buffer = Data()
        private var head: (request: Request, length: Int?, chunked: Bool)?
        private var chunks = Data()
        /// The client waits for permission to send its body.
        private(set) var wantsContinue = false
        var isEmpty: Bool { buffer.isEmpty && head == nil }

        mutating func add(_ d: Data) { buffer.append(d) }
        mutating func continued() { wantsContinue = false }

        /// The next whole request, or nil until more has arrived.
        mutating func next() throws -> Request? {
            if head == nil {
                // Empty lines before a request are allowed.
                while buffer.starts(with: [13, 10]) { buffer.removeFirst(2) }
                guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if buffer.count > HTTP.headLimit { throw Refusal(status: 431, message: "The headers are too long.") }
                    return nil
                }
                guard end.lowerBound - buffer.startIndex <= HTTP.headLimit else { throw Refusal(status: 431, message: "The headers are too long.") }
                let h = try parse(buffer[buffer.startIndex..<end.lowerBound])
                if h.2 || (h.1 ?? 0) > 0, let no = gate?(h.0) { throw no }
                head = h
                buffer = Data(buffer[end.upperBound...])
                chunks = Data()
                wantsContinue = head?.request.headers["expect"]?.lowercased() == "100-continue"
            }
            guard var h = head else { return nil }
            if h.chunked { guard try unchunk() else { return nil }; h.request.body = chunks } else if let n = h.length {
                guard buffer.count >= n else { return nil }
                h.request.body = Data(buffer.prefix(n))
                buffer = Data(buffer.dropFirst(n))
            }
            head = nil
            wantsContinue = false
            return h.request
        }

        private func parse(_ d: Data) throws -> (Request, Int?, Bool) {
            guard let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { throw Refusal(status: 400, message: "The request could not be read.") }
            var lines = s.components(separatedBy: "\r\n")
            let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            guard first.count == 3, first[2].hasPrefix("HTTP/1."), !first[0].isEmpty, first[1].hasPrefix("/") else { throw Refusal(status: 400, message: "That isn't an HTTP request.") }
            var headers: [String: String] = [:]
            for l in lines {
                guard let c = l.firstIndex(of: ":"), c > l.startIndex else { throw Refusal(status: 400, message: "A header line has no colon.") }
                let k = l[..<c].lowercased(), v = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
                guard !k.contains(" ") else { throw Refusal(status: 400, message: "A header name has a space in it.") }
                // Two lengths or hosts are how requests are smuggled past checks.
                if headers[k] != nil, ["content-length", "host", "authorization", "origin", "transfer-encoding"].contains(k) { throw Refusal(status: 400, message: "“\(k)” was sent twice.") }
                headers[k] = headers[k].map { $0 + ", " + v } ?? v
            }
            let parts = first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var query: [String: String] = [:]
            for p in (parts.count > 1 ? parts[1] : "").split(separator: "&") {
                let kv = p.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
                query[kv[0]] = kv.count > 1 ? kv[1] : ""
            }
            let coding = headers["transfer-encoding"]?.lowercased()
            if let coding, coding != "chunked" { throw Refusal(status: 501, message: "Only chunked transfer encoding is understood, not “\(coding)”.") }
            var length: Int?
            if coding == nil, let l = headers["content-length"] {
                guard let n = Int(l), n >= 0, l.allSatisfy(\.isNumber) else { throw Refusal(status: 400, message: "“Content-Length” isn't a number.") }
                guard n <= HTTP.bodyLimit else { throw Refusal(status: 413, message: "The request is larger than \(HTTP.bodyLimit >> 20) MB. Send paths of files instead of what is in them.") }
                length = n
            }
            let keep = headers["connection"]?.lowercased()
            return (Request(method: first[0], path: parts[0], query: query, headers: headers, body: Data(), keepAlive: first[2] == "HTTP/1.1" ? keep != "close" : keep == "keep-alive"), length, coding != nil)
        }

        /// Reads the chunks that are there. True once the last one is.
        private mutating func unchunk() throws -> Bool {
            var at = buffer.startIndex
            // (Once for all of them: thousands of small chunks would copy what follows them thousands of times.)
            defer { if at > buffer.startIndex { buffer = Data(buffer[at...]) } }
            while let end = buffer[at...].range(of: Data("\r\n".utf8)) {
                let line = String(data: buffer[at..<end.lowerBound], encoding: .ascii)?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                guard line.count < 9, let n = Int(line, radix: 16), n >= 0 else { throw Refusal(status: 400, message: "A chunk has no length.") }
                guard chunks.count + n <= HTTP.bodyLimit else { throw Refusal(status: 413, message: "The request is larger than \(HTTP.bodyLimit >> 20) MB.") }
                let rest = buffer[end.upperBound...]
                if n == 0 {
                    // Then only trailers, which nobody needs.
                    if rest.starts(with: [13, 10]) { at = end.upperBound + 2; return true }
                    guard let done = rest.range(of: Data("\r\n\r\n".utf8)) else { return false }
                    at = done.upperBound
                    return true
                }
                guard rest.count >= n + 2 else { return false }
                chunks.append(rest.prefix(n))
                at = end.upperBound + n + 2
            }
            if buffer.endIndex - at > 1024 { throw Refusal(status: 400, message: "A chunk has no length.") }
            return false
        }
    }

    private static let reasons = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 413: "Content Too Large", 431: "Request Header Fields Too Large", 500: "Internal Server Error", 501: "Not Implemented", 503: "Service Unavailable"]

    static func head(_ status: Int, type: String, length: Int?, keepAlive: Bool, more: [String: String] = [:]) -> Data {
        var h = "HTTP/1.1 \(status) \(reasons[status] ?? "Status")\r\nContent-Type: \(type)\r\n"
        h += length.map { "Content-Length: \($0)\r\n" } ?? "Transfer-Encoding: chunked\r\n"
        // Nothing here is for browsers, and nothing should be kept.
        h += "Connection: \(keepAlive ? "keep-alive" : "close")\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
        for (k, v) in more.sorted(by: { $0.key < $1.key }) { h += "\(k): \(v.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " "))\r\n" }
        return Data((h + "\r\n").utf8)
    }

    static func chunk(_ d: Data) -> Data { Data("\(String(d.count, radix: 16))\r\n".utf8) + d + Data("\r\n".utf8) }
}
