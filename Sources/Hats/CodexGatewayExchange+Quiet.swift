import Foundation
import NIOCore
import NIOHTTP1

extension CodexGatewayExchange {
    func send() {
        guard case .waiting = phase, session != nil else { return }
        server.quiet.admit { [weak self, state = server.state] flight in
            let login = state.login
            return {
                guard let self else { return flight.land() }
                self.queue.addOperation { self.send(on: login, in: flight) }
            }
        }
    }

    private func send(on login: CodexGatewayLogin?, in flight: CodexGatewayFlight) {
        guard case .waiting = phase, let session else { return flight.land() }
        self.flight = flight
        isFirstAfterAWrite = flight.isFirstAfterAWrite
        guard let login else { return refuse(CodexHeldAnswer.nothingWorn) }
        if tried.contains(login.hatID), let (http, held) = limitAnswer {
            landTheFlight()
            return passTheLimitOn(http, held, tried: tried)
        }
        let target = CodexGatewayPaths.upstreamURL(base: server.upstream, path: request.path, query: request.query)
        guard let target else {
            return refuse("the request could not be addressed")
        }
        self.login = login
        attempt += 1
        let task = session.dataTask(with: upstreamRequest(to: target, as: login))
        self.task = task
        askedAt = Date()
        task.resume()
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
        let unread = createUnreadLine()
        let progress = self.progress
        let server = self.server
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
            guard let flight, !flight.hasLanded else { return }
            progress.note()
            Self.landWhenUnread(flight, on: channel, progress: progress, server: server, line: unread)
        }
    }

    private func createUnreadLine() -> [String: String] {
        [
            "path": request.path,
            "hat": login.map { String($0.hatID.prefix(8)) } ?? "-",
        ]
    }

    private static func landWhenUnread(
        _ flight: CodexGatewayFlight,
        on channel: Channel,
        progress: CodexGatewayProgress,
        server: CodexGatewayServer,
        line: [String: String]
    ) {
        guard !flight.hasLanded else { return }
        channel.getOption(ChannelOptions.bufferedWritableBytes).whenComplete { result in
            if case .success(let buffered) = result { progress.noteBuffered(buffered) }
            let left = server.unreadGrace - progress.secondsSinceTheLast
            guard left <= 0 else {
                let next = min(left, server.unreadGrace / 4)
                return DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + next) {
                    landWhenUnread(flight, on: channel, progress: progress, server: server, line: line)
                }
            }
            guard flight.isFirstToLand() else { return }
            server.journaling("codexGateway.flightLandedUnread", line)
        }
    }
}
