import Foundation
import NIOCore
import NIOHTTP1

final class CodexGatewayHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    static let threadHeader = "session-id"

    private let server: CodexGatewayServer
    private var head: HTTPRequestHead?
    private var body = Data()
    private var refusedBody = false
    private var exchange: CodexGatewayExchange?
    private var context: ChannelHandlerContext?
    private var line = CodexGatewayLine()

    init(server: CodexGatewayServer) { self.server = server }

    func handlerAdded(context: ChannelHandlerContext) {
        self.context = context
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        self.context = nil
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            self.head = head
            body = Data()
            refusedBody = !GatewayBodyLimit.allowsDeclaredLength(in: head.headers, limit: server.maxBodyBytes)
            if refusedBody { serveOrQueue(.tooLarge, context: context) }
        case .body(var buffer):
            guard !refusedBody else { return }
            let fits = GatewayBodyLimit.allows(
                buffered: body.count,
                incoming: buffer.readableBytes,
                limit: server.maxBodyBytes
            )
            guard fits else {
                refusedBody = true
                body = Data()
                serveOrQueue(.tooLarge, context: context)
                return
            }
            if let bytes = buffer.readBytes(length: buffer.readableBytes) { body.append(contentsOf: bytes) }
        case .end:
            defer {
                head = nil
                body = Data()
            }
            guard let head, !refusedBody else { return }
            serveOrQueue(.request(head, body), context: context)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        exchange?.cancel()
        exchange = nil
        line.drop()
        context.fireChannelInactive()
    }

    private func serveOrQueue(_ item: CodexGatewayWaiting, context: ChannelHandlerContext) {
        guard !line.isClosing else { return }
        guard exchange == nil else {
            if !line.isQueued(item) { context.close(promise: nil) }
            return
        }
        serve(item, context: context)
    }

    private func takeTheNextWaiting() {
        exchange = nil
        guard let context else { return }
        while exchange == nil, let next = line.takeTheFirst() {
            serve(next, context: context)
        }
    }

    private func serve(_ item: CodexGatewayWaiting, context: ChannelHandlerContext) {
        switch item {
        case .request(let head, let body):
            handle(head, body: body, context: context)
        case .tooLarge:
            answer(context, .payloadTooLarge, CodexHeldAnswer.refusal("the request is too large"))
        }
    }

    private func handle(_ head: HTTPRequestHead, body: Data, context: ChannelHandlerContext) {
        let route = CodexGatewayPaths.route(
            method: head.method.rawValue,
            uri: head.uri,
            secret: server.secret,
            upgrade: head.headers.first(name: "upgrade")
        )
        switch route {
        case .notFound:
            answer(context, .notFound, CodexHeldAnswer.refusal("no such path"))
        case .upgradeRequired:
            answer(context, .upgradeRequired, CodexHeldAnswer.refusal("this gateway speaks HTTP only"), close: true)
        case .sessionsAtRisk:
            answer(context, .ok, Data(server.sessionsAtRiskText.utf8), type: SessionsAtRisk.contentType)
        case .forward(let path, let query, _):
            let thread = head.headers.first(name: Self.threadHeader)
            if let thread, !thread.isEmpty { server.state.noteThread(thread) }
            let request = CodexGatewayExchange.Request(
                method: head.method.rawValue,
                path: path,
                query: query,
                headers: head.headers.map { ($0.name, $0.value) },
                body: body
            )
            let exchange = CodexGatewayExchange(channel: context.channel, server: server, request: request)
            exchange.onEnd = { [weak self] in self?.takeTheNextWaiting() }
            self.exchange = exchange
            exchange.start()
        }
    }

    private func answer(
        _ context: ChannelHandlerContext,
        _ status: HTTPResponseStatus,
        _ body: Data,
        type: String = "application/json",
        close: Bool = false
    ) {
        var headers = HTTPHeaders()
        headers.add(name: "Content-Type", value: type)
        headers.add(name: "Content-Length", value: String(body.count))
        if close {
            headers.add(name: "Connection", value: "close")
            line.isClosing = true
        }
        let head = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        var buffer = context.channel.allocator.buffer(capacity: body.count)
        buffer.writeBytes(body)
        context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
        let flushed = context.writeAndFlush(wrapOutboundOut(.end(nil)))
        guard close else { return }
        flushed.whenComplete { _ in context.close(promise: nil) }
    }
}
