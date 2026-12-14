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
        queue.addOperation { [self] in
            let login = server.state.login
            guard case .waiting = phase, let login, tried.contains(login.hatID), let (http, held) = limitAnswer else {
                return send(on: login)
            }
            passTheLimitOn(http, held, tried: tried)
        }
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
        let onEnd = self.onEnd
        if let flight { landUnreadAfterTheGrace(flight) }
        channel.eventLoop.execute { [channel] in
            guard channel.isActive else {
                flight?.land()
                return
            }
            let written = channel.eventLoop.makePromise(of: Void.self)
            written.futureResult.whenComplete { result in
                flight?.land()
                guard case .success = result else { return channel.close(promise: nil) }
                onEnd?()
            }
            channel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: written)
        }
    }

    private func landUnreadAfterTheGrace(_ flight: CodexGatewayFlight) {
        let line = ["path": request.path, "hat": login.map { String($0.hatID.prefix(8)) } ?? "-"]
        progress.note()
        Self.landWhenUnread(flight, progress: progress, server: server, line: line)
    }

    private static func landWhenUnread(
        _ flight: CodexGatewayFlight,
        progress: CodexGatewayProgress,
        server: CodexGatewayServer,
        line: [String: String]
    ) {
        guard !flight.hasLanded else { return }
        let left = server.unreadGrace - progress.secondsSinceTheLast
        guard left <= 0 else {
            return DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + left) {
                landWhenUnread(flight, progress: progress, server: server, line: line)
            }
        }
        guard flight.isFirstToLand() else { return }
        server.journaling("codexGateway.flightLandedUnread", line)
    }
}
