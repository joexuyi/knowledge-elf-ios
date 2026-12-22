import Foundation
import Network

/// Minimal static-file HTTP server bound to 127.0.0.1 only, used to
/// serve the bundled game directory to the WebView over
/// http://127.0.0.1:<random-port>/ so the game behaves exactly as it
/// does on its origin site: fetch('data/questions.json') works,
/// fetch() of the speech MP3s works, and localStorage saves persist
/// in the WebView's default (persistent) website data store.
///
/// - Loopback interface only (NWParameters.requiredInterfaceType),
///   ephemeral port chosen by the system.
/// - GET / HEAD, single-range requests (media fallback), correct
///   MIME types for the game's file kinds, `Connection: close`.
final class LocalServer {

    private let root: URL
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.joexuyi.knowledgeelf.server",
                                      attributes: .concurrent)
    private(set) var port: UInt16 = 0

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    /// Starts listening; completion receives the bound port, or nil
    /// on failure (caller falls back to loading the files directly).
    func start(completion: @escaping (UInt16?) -> Void) {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: params) else {
            completion(nil)
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                if let boundPort = self.listener?.port?.rawValue {
                    self.port = boundPort
                    completion(boundPort)
                } else {
                    completion(nil)
                }
            case .failed, .cancelled:
                completion(nil)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
    }

    // MARK: - Connection handling

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection, buffer: Data())
    }

    private func receiveRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            var accumulated = buffer
            if let data = data {
                accumulated.append(data)
            }
            let headerEnd = accumulated.range(of: Data([13, 10, 13, 10]))
            if headerEnd != nil || accumulated.count > 65536 {
                self.respond(connection, requestData: accumulated)
            } else if error == nil && !isComplete {
                self.receiveRequest(connection, buffer: accumulated)
            } else {
                connection.cancel()
            }
        }
    }

    private func respond(_ connection: NWConnection, requestData: Data) {
        guard let headerText = String(data: requestData, encoding: .utf8) else {
            send(connection, status: 400, body: Data())
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            send(connection, status: 400, body: Data())
            return
        }
        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            send(connection, status: 400, body: Data())
            return
        }
        let method = parts[0].uppercased()
        var rawPath = parts[1]
        if let queryIndex = rawPath.firstIndex(of: "?") {
            rawPath = String(rawPath[..<queryIndex])
        }
        if let hashIndex = rawPath.firstIndex(of: "#") {
            rawPath = String(rawPath[..<hashIndex])
        }
        let decoded = rawPath.removingPercentEncoding ?? rawPath
        var relative = decoded
        while relative.hasPrefix("/") {
            relative.removeFirst()
        }
        if relative.isEmpty {
            relative = "index.html"
        }
        let fileURL = root.appendingPathComponent(relative).standardizedFileURL
        // Never serve anything outside the game directory.
        guard fileURL.path.hasPrefix(root.path) else {
            send(connection, status: 403, body: Data())
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attributes[.size] as? NSNumber)?.intValue else {
            let body = Data("not found".utf8)
            send(connection, status: 404, body: body,
                 contentType: "text/plain; charset=utf-8")
            return
        }

        let contentType = Self.mimeType(forExtension: fileURL.pathExtension.lowercased())

        // Single-range support (the game's <audio> fallback asks for
        // ranges; fetch() of the MP3s does not, but stay correct).
        var rangeStart = 0
        var rangeEnd = fileSize - 1
        var status = 200
        var extraHeaders: [String] = []
        let rangeHeader = lines.first(where: { $0.lowercased().hasPrefix("range:") })
        if let rangeHeader = rangeHeader, fileSize > 0 {
            let value = rangeHeader.dropFirst("range:".count)
                .trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("bytes=") {
                let spec = value.dropFirst("bytes=".count)
                let bounds = spec.components(separatedBy: "-")
                if bounds.count == 2 {
                    let startText = bounds[0]
                    let endText = bounds[1]
                    if startText.isEmpty, let suffix = Int(endText), suffix > 0 {
                        rangeStart = max(0, fileSize - suffix)
                        rangeEnd = fileSize - 1
                        status = 206
                    } else if let start = Int(startText) {
                        rangeStart = start
                        rangeEnd = endText.isEmpty ? fileSize - 1
                            : min(Int(endText) ?? (fileSize - 1), fileSize - 1)
                        status = 206
                    }
                    if status == 206 {
                        if rangeStart > rangeEnd || rangeStart >= fileSize {
                            send(connection, status: 416, body: Data(),
                                 extraHeaders: ["Content-Range: bytes */\(fileSize)"])
                            return
                        }
                        extraHeaders.append(
                            "Content-Range: bytes \(rangeStart)-\(rangeEnd)/\(fileSize)")
                    }
                }
            }
        }

        if method == "HEAD" {
            send(connection, status: status, body: Data(),
                 contentType: contentType,
                 contentLength: rangeEnd - rangeStart + 1,
                 extraHeaders: extraHeaders)
            return
        }
        guard method == "GET" else {
            send(connection, status: 405, body: Data())
            return
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            send(connection, status: 500, body: Data())
            return
        }
        defer { try? handle.close() }
        let length = rangeEnd - rangeStart + 1
        try? handle.seek(toOffset: UInt64(rangeStart))
        let body = handle.readData(ofLength: length)
        send(connection, status: status, body: body,
             contentType: contentType,
             contentLength: body.count,
             extraHeaders: extraHeaders)
    }

    private func send(_ connection: NWConnection, status: Int, body: Data,
                      contentType: String? = nil, contentLength: Int? = nil,
                      extraHeaders: [String] = []) {
        var header = "HTTP/1.1 \(status) \(Self.statusText(status))\r\n"
        if let contentType = contentType {
            header += "Content-Type: \(contentType)\r\n"
        }
        header += "Content-Length: \(contentLength ?? body.count)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        header += "Cache-Control: no-cache\r\n"
        for extra in extraHeaders {
            header += "\(extra)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func statusText(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 416: return "Range Not Satisfiable"
        default: return "Internal Server Error"
        }
    }

    private static func mimeType(forExtension ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        case "m4a": return "audio/mp4"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}
