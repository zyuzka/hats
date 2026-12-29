import Foundation

final class ClaudeTurns {
    typealias Turn = (_ done: @escaping () -> Void) -> Void

    private let queue = DispatchQueue(label: "hats.claude-questions", qos: .userInitiated)
    private var waiting: [Turn] = []
    private var running: Turn?
    private var attempt = 0
    private var isPaused = false
    private(set) var isOver = false

    func take(_ turn: @escaping Turn) {
        guard !isOver else { return }
        waiting.append(turn)
        startTheNext()
    }

    func ask<Answer>(_ question: @escaping () -> Answer, then use: @escaping (Answer) -> Void) {
        let asked = attempt
        queue.async {
            let answer = question()
            DispatchQueue.main.async { [self] in
                guard !isOver, asked == attempt else { return }
                use(answer)
            }
        }
    }

    func tell(_ news: @escaping () -> Void) { queue.async(execute: news) }

    func pause() {
        isPaused = true
        attempt += 1
    }

    func resume() {
        isPaused = false
        guard !isOver, let running else { return startTheNext() }
        start(running)
    }

    func stop() {
        isOver = true
        waiting = []
        running = nil
    }

    private func startTheNext() {
        guard running == nil, !isPaused, !waiting.isEmpty else { return }
        start(waiting.removeFirst())
    }

    private func start(_ turn: @escaping Turn) {
        attempt += 1
        let own = attempt
        running = turn
        turn { [weak self] in
            guard let self, own == attempt, running != nil else { return }
            running = nil
            startTheNext()
        }
    }
}
