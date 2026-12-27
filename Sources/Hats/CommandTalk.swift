import Darwin
import Foundation

struct CommandTalk {
    private static let sliceMilliseconds: Int32 = 50
    private static let chunk = 1 << 16
    private static let roundsAfterTheExit = 16

    private var writer: FileHandle?
    private var readers: [FileHandle?]
    private var received: [Data]
    private let input: [UInt8]
    private var sent = 0

    var isDelivered: Bool { sent == input.count }

    var output: Data { received[0] }

    var errors: Data { received[1] }

    init(output: FileHandle, errors: FileHandle, input: Data?, writer: FileHandle) {
        readers = [
            output,
            errors,
        ]
        received = [
            Data(),
            Data(),
        ]
        self.input = input.map { [UInt8]($0) } ?? []
        self.writer = writer
        readers.compactMap { $0 }.forEach(Self.stopBlocking)
        Self.stopBlocking(writer)
        if self.input.isEmpty || !PipeSignal.hasTurnedOff(for: writer.fileDescriptor) { closeTheWriter() }
    }

    mutating func hasSeenTheExit(_ exited: DispatchSemaphore, by deadline: DispatchTime) -> Bool {
        while DispatchTime.now() < deadline {
            if readers.allSatisfy({ $0 == nil }), writer == nil { return exited.wait(timeout: deadline) == .success }
            if exited.wait(timeout: .now()) == .success {
                takeWhatTheCommandLeft()
                return true
            }
            _ = hasMoved(within: Self.sliceMilliseconds)
        }
        guard exited.wait(timeout: .now()) == .success else { return false }
        takeWhatTheCommandLeft()

        return true
    }

    mutating func close() {
        closeTheWriter()
        for index in readers.indices { closeReader(index) }
    }

    private static func stopBlocking(_ handle: FileHandle) {
        let descriptor = handle.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    }

    private mutating func takeWhatTheCommandLeft() {
        for _ in 0..<Self.roundsAfterTheExit {
            guard hasMoved(within: 0) else { return }
        }
    }

    private mutating func hasMoved(within milliseconds: Int32) -> Bool {
        var watched = [pollfd(fd: writer?.fileDescriptor ?? -1, events: Int16(POLLOUT), revents: 0)]
        watched += readers.map { pollfd(fd: $0?.fileDescriptor ?? -1, events: Int16(POLLIN), revents: 0) }
        let ready = poll(&watched, nfds_t(watched.count), milliseconds)
        if ready < 0 { return errno == EINTR }
        if watched[0].revents != 0 { send() }
        for index in readers.indices where watched[index + 1].revents != 0 { receive(index) }

        return ready > 0
    }

    private mutating func send() {
        guard let writer else { return }
        let count = input[sent...].prefix(Self.chunk).withUnsafeBytes {
            Darwin.write(writer.fileDescriptor, $0.baseAddress, $0.count)
        }
        if count > 0 { sent += count }
        let isBroken = count < 0 && errno != EAGAIN && errno != EINTR
        if isBroken || isDelivered { closeTheWriter() }
    }

    private mutating func receive(_ index: Int) {
        guard let reader = readers[index] else { return }
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        let count = Darwin.read(reader.fileDescriptor, &buffer, buffer.count)
        if count > 0 {
            received[index].append(contentsOf: buffer[0..<count])
            return
        }
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        closeReader(index)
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
