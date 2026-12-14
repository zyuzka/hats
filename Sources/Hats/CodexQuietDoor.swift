import Foundation

struct CodexLineSkip {
    let isNeeded: () -> Bool
    let instead: () -> Void
}

final class CodexQuietDoor: @unchecked Sendable {
    private let lock = NSLock()
    private var serving: CodexGatewayQuiet?
    private var running: CodexWriteJob?
    private var waiting: [CodexWriteJob] = []

    var quiet: CodexGatewayQuiet? { locked { serving } }

    func serve(_ quiet: CodexGatewayQuiet) {
        let job: CodexWriteJob? = locked {
            serving = quiet
            return running
        }
        job?.alsoHold(quiet)
    }

    func retire(_ quiet: CodexGatewayQuiet) {
        locked { if serving === quiet { serving = nil } }
    }

    func line(_ writer: CodexQuietWriter, skipping skip: CodexLineSkip?, _ work: @escaping (CodexWriteJob) -> Void) {
        let job = CodexWriteJob(writer: writer, door: self, skip: skip, work: work)
        let (isFirst, quiet): (Bool, CodexGatewayQuiet?) = locked {
            guard running == nil else {
                waiting.append(job)
                return (false, nil)
            }
            running = job
            return (true, serving)
        }
        if isFirst { begin(job, on: quiet) }
    }

    func finished(_ job: CodexWriteJob) {
        let (next, quiet): (CodexWriteJob?, CodexGatewayQuiet?) = locked {
            guard running === job else { return (nil, nil) }
            running = nil
            guard !waiting.isEmpty else { return (nil, nil) }
            let next = waiting.removeFirst()
            running = next
            return (next, serving)
        }
        if let next { begin(next, on: quiet) }
    }

    private func begin(_ job: CodexWriteJob, on quiet: CodexGatewayQuiet?) {
        if let skip = job.skip, !skip.isNeeded() {
            skip.instead()
            return finished(job)
        }
        guard let quiet else { return job.work(job) }
        quiet.hush(job.writer) { hush in
            job.alsoHold(hush)
            job.work(job)
        }
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

final class CodexWriteJob: @unchecked Sendable {
    let writer: CodexQuietWriter
    let skip: CodexLineSkip?
    let work: (CodexWriteJob) -> Void
    private weak var door: CodexQuietDoor?
    private let lock = NSLock()
    private var hushes: [CodexHush] = []
    private var lastTouch: DispatchTime?
    private var isOver = false

    init(
        writer: CodexQuietWriter,
        door: CodexQuietDoor,
        skip: CodexLineSkip?,
        work: @escaping (CodexWriteJob) -> Void
    ) {
        self.writer = writer
        self.door = door
        self.skip = skip
        self.work = work
    }

    func noteTheDiskTouched() {
        lock.lock()
        defer { lock.unlock() }
        lastTouch = .now()
    }

    func alsoHold(_ quiet: CodexGatewayQuiet) {
        alsoHold(quiet.createClosingHush())
    }

    func alsoHold(_ hush: CodexHush) {
        lock.lock()
        let isLate = isOver
        let touch = lastTouch
        if !isLate { hushes.append(hush) }
        lock.unlock()
        guard isLate else { return }
        if let touch { hush.noteTheDiskTouched(at: touch) }
        hush.settle()
    }

    func close() {
        lock.lock()
        isOver = true
        let held = hushes
        let touch = lastTouch
        lock.unlock()
        let reopened = DispatchGroup()
        for hush in held {
            reopened.enter()
            if let touch { hush.noteTheDiskTouched(at: touch) }
            hush.settle { reopened.leave() }
        }
        reopened.notify(queue: .global(qos: .utility)) { [self] in door?.finished(self) }
    }
}
