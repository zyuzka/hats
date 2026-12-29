import Foundation

final class ClaudeTurns {
    typealias Turn = (_ done: @escaping () -> Void) -> Void

    private let queue = DispatchQueue(label: "hats.claude-questions", qos: .userInitiated)
    private var waiting: [Turn] = []
    private var isTaken = false
    private var isPaused = false
    private var heldBack: [() -> Void] = []
    private(set) var isOver = false

    func take(_ turn: @escaping Turn) {
        guard !isOver else { return }
        waiting.append(turn)
        startTheNext()
    }

    func ask<Answer>(_ question: @escaping () -> Answer, then use: @escaping (Answer) -> Void) {
        queue.async {
            let answer = question()
            DispatchQueue.main.async { [self] in
                guard !isOver else { return }
                guard !isPaused else { return heldBack.append { [self] in ask(question, then: use) } }
                use(answer)
            }
        }
    }

    func tell(_ news: @escaping () -> Void) { queue.async(execute: news) }

    func pause() { isPaused = true }

    func resume() {
        isPaused = false
        let questions = heldBack
        heldBack = []
        questions.forEach { $0() }
        startTheNext()
    }

    func stop() {
        isOver = true
        waiting = []
        heldBack = []
    }

    private func startTheNext() {
        guard !isTaken, !isPaused, !waiting.isEmpty else { return }
        isTaken = true
        var hasEnded = false
        waiting.removeFirst()({ [weak self] in
            guard let self, !hasEnded else { return }
            hasEnded = true
            isTaken = false
            startTheNext()
        })
    }
}
