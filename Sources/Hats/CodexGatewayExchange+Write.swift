import Foundation
import NIOCore
import NIOHTTP1

extension CodexGatewayExchange {
    func refuse(_ message: String, status: HTTPResponseStatus = .badRequest) {
        let body = CodexHeldAnswer.refusal(message)
        var headers = HTTPHeaders()
        headers.add(name: "Content-Type", value: "application/json")
        headers.add(name: "Content-Length", value: String(body.count))
        write(.head(HTTPResponseHead(version: .http1_1, status: status, headers: headers)))
        writeBody(body)
        finish()
    }

    func writeHead(of http: HTTPURLResponse, length: Int? = nil) {
        var headers = HTTPHeaders()
        for (name, value) in UpstreamRelay.relayedHeaders(from: http.allHeaderFields) {
            headers.add(name: name, value: value)
        }
        if let length { headers.add(name: "Content-Length", value: String(length)) }
        write(.head(HTTPResponseHead(
            version: .http1_1,
            status: HTTPResponseStatus(statusCode: http.statusCode),
            headers: headers
        )))
    }

    func writeBody(_ data: Data) {
        guard !data.isEmpty else { return }
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(
                start,
                offsetBy: Self.bodyPieceBytes,
                limitedBy: data.endIndex
            ) ?? data.endIndex
            var buffer = channel.allocator.buffer(capacity: end - start)
            buffer.writeBytes(data[start..<end])
            write(.body(.byteBuffer(buffer)))
            start = end
        }
    }

    func finish() {
        phase = .done
        writeTheEnd()
        session?.finishTasksAndInvalidate()
        session = nil
    }

    func hangUp() {
        phase = .done
        landTheFlight()
        session?.invalidateAndCancel()
        session = nil
        channel.eventLoop.execute { [channel] in
            guard channel.isActive else { return }
            channel.close(promise: nil)
        }
    }

    func write(_ part: HTTPServerResponsePart) {
        let progress = self.progress
        channel.eventLoop.execute { [channel] in
            guard channel.isActive else { return }
            let written = channel.eventLoop.makePromise(of: Void.self)
            written.futureResult.whenSuccess { progress.note() }
            channel.writeAndFlush(part, promise: written)
        }
    }
}
