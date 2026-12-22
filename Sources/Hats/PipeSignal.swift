import Foundation

enum PipeSignal {
    static func hasTurnedOff(for descriptor: Int32) -> Bool {
        fcntl(
            descriptor,
            F_SETNOSIGPIPE,
            1
        ) == 0
    }

    static func hasWritten(_ data: Data, to writer: FileHandle) -> Bool {
        guard hasTurnedOff(for: writer.fileDescriptor) else { return false }

        return (try? writer.write(contentsOf: data)) != nil
    }
}
