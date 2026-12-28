import Darwin

enum ProcessParents {
    private static let longestChain = 16

    static func isDescendant(_ pid: Int32, of ancestor: Int32) -> Bool {
        var current = pid
        for _ in 1...longestChain {
            guard let parent = findParent(of: current), parent > 1 else { return false }
            guard parent != ancestor else { return true }
            current = parent
        }

        return false
    }

    private static func findParent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        let read = proc_pidinfo(
            pid,
            PROC_PIDT_SHORTBSDINFO,
            0,
            &info,
            size
        )
        guard read == size else { return nil }

        return Int32(bitPattern: info.pbsi_ppid)
    }
}
