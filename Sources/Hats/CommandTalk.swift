import Darwin
import Foundation

struct CommandTalk {
    typealias Poll = (UnsafeMutablePointer<pollfd>, nfds_t, Int32) -> Int32

    enum End: Equatable {
        case exited
        case silent
        case broken(Int32)
    }

    private enum Move { case moved, quiet, interrupted }

    private static let sliceMilliseconds = 50
    private static let retryMicroseconds: useconds_t = 1000
    private static let chunk = 1 << 16
    private static let roundsAfterTheExit = 16
    private static let passing = [EAGAIN, EINTR]

    private let poll: Poll
    private var writer: FileHandle?
    private var readers: [FileHandle?]
    private var received: [Data]
    private let input: [UInt8]
    private var sent = 0
    private var failure: Int32?

    var isDelivered: Bool { sent == input.count }
    var output: Data { received[0] }
    var errors: Data { received[1] }

    init(
        output: FileHandle,
        errors: FileHandle,
        input: Data?,
        writer: FileHandle,
        poll: @escaping Poll
    ) {
        self.poll = poll
        readers = [output, errors]
        received = [Data(), Data()]
        self.input = input.map { [UInt8]($0) } ?? []
        self.writer = writer
        for handle in [output, errors, writer] { PipeSignal.stopBlocking(handle.fileDescriptor) }
        if self.input.isEmpty || !PipeSignal.hasTurnedOff(for: writer.fileDescriptor) { closeTheWriter() }
    }

    mutating func getEnd(_ exited: DispatchSemaphore, by deadline: DispatchTime) -> End {
        while failure == nil {
            if readers.allSatisfy({ $0 == nil }), writer == nil {
                return exited.wait(timeout: deadline) == .success ? .exited : .silent
            }
            if exited.wait(timeout: .now()) == .success { return getEndAfterTheExit(by: deadline) }
            let left = deadline.millisecondsLeft
            guard left > 0 else { return .silent }
            _ = move(within: min(Self.sliceMilliseconds, left))
        }

        return .broken(failure ?? 0)
    }

    mutating func close() {
        closeTheWriter()
        for index in readers.indices { closeReader(index) }
    }

    private mutating func getEndAfterTheExit(by deadline: DispatchTime) -> End {
        var rounds = 0
        while rounds < Self.roundsAfterTheExit {
            let move = move(within: 0)
            if let failure { return .broken(failure) }
            switch move {
            case .quiet: return .exited
            case .moved: rounds += 1
            case .interrupted:
                guard DispatchTime.now() < deadline else { return .silent }
            }
        }

        return .exited
    }

    private mutating func move(within milliseconds: Int) -> Move {
        let handles = [writer] + readers
        var watched = handles.enumerated().map { index, handle in
            pollfd(
                fd: handle?.fileDescriptor ?? -1,
                events: Int16(index == 0 ? POLLOUT : POLLIN),
                revents: 0
            )
        }
        let ready = poll(
            &watched,
            nfds_t(watched.count),
            Int32(milliseconds)
        )
        if ready < 0 {
            note(errno)
            usleep(Self.retryMicroseconds)
            return .interrupted
        }
        if watched[0].revents != 0 { send() }
        for index in readers.indices where watched[index + 1].revents != 0 { receive(index) }

        return ready > 0 ? .moved : .quiet
    }

    private mutating func note(_ code: Int32) {
        if !Self.passing.contains(code) { failure = code }
    }

    private mutating func send() {
        guard let writer else { return }
        let count = input[sent...].prefix(Self.chunk).withUnsafeBytes {
            Darwin.write(
                writer.fileDescriptor,
                $0.baseAddress,
                $0.count
            )
        }
        let isBroken = count < 0 && !Self.passing.contains(errno)
        if count > 0 { sent += count }
        if isBroken || isDelivered { closeTheWriter() }
    }

    private mutating func receive(_ index: Int) {
        guard let reader = readers[index] else { return }
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        let count = Darwin.read(
            reader.fileDescriptor,
            &buffer,
            buffer.count
        )
        if count < 0 { note(errno) }
        if count > 0 { received[index].append(contentsOf: buffer[0..<count]) }
        if count == 0 { closeReader(index) }
    }

    private mutating func closeTheWriter() {
        try? writer?.close()
        writer = nil
    }

    private mutating func closeReader(_ index: Int) {
        try? readers[index]?.close()
        readers[index] = nil
    }
}
