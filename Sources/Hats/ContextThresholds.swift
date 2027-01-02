import Foundation

enum AfterSave: String, Codable, Equatable, CaseIterable {
    case tell
    case offerClear = "offer_clear"
    case offerExit = "offer_exit"
    case clear
}

struct ContextThresholds: Codable, Equatable {
    static let defaultWarn = 80
    static let defaultSave = 90
    static let defaultsRevision = 1
    static let formerDefaults = (warn: 60, save: 70)
    static let warnRange = 10...94
    static let saveRange = 11...95
    static let defaultDrainMinutes = 10
    static let drainMinutesRange = 1...60

    var warnPercent: Int? = ContextThresholds.defaultWarn
    var savePercent: Int? = ContextThresholds.defaultSave
    var afterSave = AfterSave.offerClear
    var drain = false
    var drainMinutes = ContextThresholds.defaultDrainMinutes
    var keepNotesDays: Int? = ContextThresholds.defaultKeepNotesDays
    var lastKeepNotesDays: Int?

    enum CodingKeys: String, CodingKey {
        case warnPercent
        case savePercent
        case afterSave
        case drain
        case drainMinutes
        case keepNotesDays
        case lastKeepNotesDays
        case defaultsRevision
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(warnPercent, forKey: .warnPercent)
        try c.encode(savePercent, forKey: .savePercent)
        try c.encode(afterSave, forKey: .afterSave)
        try c.encode(drain, forKey: .drain)
        try c.encode(drainMinutes, forKey: .drainMinutes)
        try c.encode(keepNotesDays, forKey: .keepNotesDays)
        try c.encodeIfPresent(lastKeepNotesDays, forKey: .lastKeepNotesDays)
        try c.encode(Self.defaultsRevision, forKey: .defaultsRevision)
    }

    private static func findPair(in c: KeyedDecodingContainer<CodingKeys>) throws -> (warn: Int?, save: Int?) {
        let warn = try findPercent(in: c, forKey: .warnPercent)
        let save = try findPercent(in: c, forKey: .savePercent)
        if !c.contains(.defaultsRevision), warn == formerDefaults.warn, save == formerDefaults.save {
            return (defaultWarn, defaultSave)
        }

        return (warn ?? getMissingWarn(below: save), save ?? getMissingSave(above: warn))
    }

    private static func getMissingWarn(below save: Int??) -> Int? {
        guard case let .some(.some(save)) = save, saveRange.contains(save) else { return defaultWarn }

        return ContextThresholds(warnPercent: nil, savePercent: save).getWarnRange().getClamped(defaultWarn)
    }

    private static func getMissingSave(above warn: Int??) -> Int? {
        guard case let .some(.some(warn)) = warn, warnRange.contains(warn) else { return defaultSave }

        return ContextThresholds(warnPercent: warn, savePercent: nil).getSaveRange().getClamped(defaultSave)
    }

    private static func findPercent(
        in c: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> Int?? {
        guard c.contains(key) else { return .none }
        if try c.decodeNil(forKey: key) { return .some(nil) }

        return .some(try c.decode(Int.self, forKey: key))
    }

    static func isAUsablePair(warn: Int?, save: Int?) -> Bool {
        if let warn, !warnRange.contains(warn) { return false }
        if let save, !saveRange.contains(save) { return false }
        guard let warn, let save else { return true }

        return warn < save
    }

    func getWarnRange() -> ClosedRange<Int> {
        guard let savePercent else { return Self.warnRange }

        return Self.warnRange.lowerBound...min(Self.warnRange.upperBound, savePercent - 1)
    }

    func getSaveRange() -> ClosedRange<Int> {
        guard let warnPercent else { return Self.saveRange }

        return max(Self.saveRange.lowerBound, warnPercent + 1)...Self.saveRange.upperBound
    }

    func getWarnBounds() -> PercentBounds {
        let anchor = savePercent.map { PercentNeighbour(label: HatsCopy.anchorAt, percent: $0) }

        return PercentBounds(getWarnRange(), below: anchor)
    }

    func getSaveBounds() -> PercentBounds {
        let warn = warnPercent.map { PercentNeighbour(label: HatsCopy.warnAt, percent: $0) }

        return PercentBounds(getSaveRange(), above: warn)
    }

    mutating func setWarn(isOn: Bool) {
        warnPercent = isOn ? getWarnRange().getClamped(Self.defaultWarn) : nil
    }

    mutating func setSave(isOn: Bool) {
        savePercent = isOn ? getSaveRange().getClamped(Self.defaultSave) : nil
    }

    mutating func setWarn(_ percent: Int) {
        guard warnPercent != nil else { return }
        warnPercent = getWarnRange().getClamped(percent)
    }

    mutating func setSave(_ percent: Int) {
        guard savePercent != nil else { return }
        savePercent = getSaveRange().getClamped(percent)
    }

    func canDrain(limits: LimitThresholds) -> Bool {
        savePercent != nil || limits.savePercent != nil
    }

    mutating func setDrainMinutes(_ minutes: Int) {
        drainMinutes = Self.drainMinutesRange.getClamped(minutes)
    }

    private static func findDrainMinutes(in c: KeyedDecodingContainer<CodingKeys>) -> Int {
        guard let minutes = try? c.decodeIfPresent(Int.self, forKey: .drainMinutes),
              drainMinutesRange.contains(minutes)
        else { return defaultDrainMinutes }

        return minutes
    }
}

extension ContextThresholds {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let pair = try? Self.findPair(in: c), Self.isAUsablePair(warn: pair.warn, save: pair.save) {
            warnPercent = pair.warn
            savePercent = pair.save
        }
        afterSave = (try? c.decodeIfPresent(AfterSave.self, forKey: .afterSave)) ?? .offerClear
        drain = (try? c.decodeIfPresent(Bool.self, forKey: .drain)) ?? false
        drainMinutes = Self.findDrainMinutes(in: c)
        keepNotesDays = Self.findKeepNotesDays(in: c)
        lastKeepNotesDays = Self.findLastKeepNotesDays(in: c)
    }
}

extension ClosedRange where Bound == Int {
    func getClamped(_ value: Int) -> Int {
        Swift.min(upperBound, Swift.max(lowerBound, value))
    }
}
