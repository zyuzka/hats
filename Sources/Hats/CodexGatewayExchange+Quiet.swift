import Foundation
import NIOCore
import NIOHTTP1

extension CodexGatewayExchange {
    func send(on login: CodexGatewayLogin?) {
        guard case .waiting = phase, let session else { return }
        guard let flight = server.quiet.admit(orHold: { [weak self] in self?.sendAfterTheQuiet() }) else { return }
        self.flight = flight
        isFirstAfterAWrite = flight.isFirstAfterAWrite
        guard let login else { return refuse(CodexHeldAnswer.nothingWorn) }
        let target = CodexGatewayPaths.upstreamURL(base: server.upstream, path: request.path, query: request.query)
        guard let target else {
            return refuse("the request could not be addressed")
        }
        self.login = login
        attempt += 1
        let task = session.dataTask(with: upstreamRequest(to: target, as: login))
        self.task = task
        task.resume()
    }

    func sendAfterTheQuiet() {
        queue.addOperation { [self] in send(on: server.state.login) }
    }

    func landTheFlight() {
        flight?.land()
        flight = nil
    }

    func noteTheFirstAnswerAfterAWrite(_ http: HTTPURLResponse, under login: CodexGatewayLogin) {
        guard isFirstAfterAWrite else { return }
        isFirstAfterAWrite = false
        server.journaling("codexGateway.quietReleased", [
            "path": request.path,
            "hat": String(login.hatID.prefix(8)),
            "status": String(http.statusCode),
        ])
    }

    func writeTheEnd() {
        let flight = self.flight
        self.flight = nil
        channel.eventLoop.execute { [channel] in
            guard channel.isActive else {
                flight?.land()
                return
            }
            let written = channel.eventLoop.makePromise(of: Void.self)
            written.futureResult.whenComplete { _ in flight?.land() }
            channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: written)
        }
    }
}
