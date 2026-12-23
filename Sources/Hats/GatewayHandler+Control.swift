import Foundation
import NIOCore
import NIOHTTP1

extension GatewayHandler {
    func isAControlPath(_ path: String) -> Bool {
        path == GatewayPaths.control || path == GatewayPaths.sessionsAtRisk || path.hasPrefix(GatewayPaths.probe)
    }

    func answerControl(path: String, head: HTTPRequestHead, context: ChannelHandlerContext) {
        let host = head.headers.first(name: "host")
        guard GatewayPaths.isFromLoopback(
            host: host,
            boundTo: server.boundPort ?? server.port
        ) else {
            Journal.log("gateway.controlRefused", ["path": path, "host": host ?? "-"])
            let denied = GatewayErrorBody.describing(
                "this control path answers only the loopback host it listens on"
            )
            respond(context: context, status: .forbidden, body: denied)
            return
        }
        if GatewayCheckGate.shared.isOpen, let nonce = GatewayCheck.findNonce(in: path) {
            let answer = GatewayCheck.ofThisLaunch.getAnswer(to: nonce, port: server.boundPort ?? server.port)
            respond(context: context, status: .ok, body: Data(answer.utf8))
            return
        }
        guard !path.hasPrefix(GatewayPaths.probe) else {
            respond(context: context, status: .notFound, body: GatewayErrorBody.describing("not a probe"))
            return
        }
        guard path == GatewayPaths.control else {
            answerSessionsAtRisk(context: context)
            return
        }
        respond(context: context, status: .ok, body: server.statusJSON())
    }
}
