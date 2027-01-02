import Foundation
import NIOCore
import NIOHTTP1

extension CodexGatewayHandler {
    func answer(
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
