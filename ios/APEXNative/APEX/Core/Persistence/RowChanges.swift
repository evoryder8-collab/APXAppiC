import Foundation

/// What a save changed in a row that all devices of a person share: the profile, the settings or the water settings.
/// Only that is sent, so a copy from before another device's change never undoes it. `src/lib/sync.ts` is the twin.
struct RowChanges: Codable, Hashable, Sendable {
    typealias Fields = [String: JSONValue]

    let columns: [String]
    /// The changed add-ons of the settings. Of a list only the entry: `recovery_history/2027-01-01`.
    let addons: [String]

    /// A number and where it comes from say something only together, and the server refuses a body fat without its source.
    private static let savedTogether = [
        ["custom_bmr", "custom_bmr_source"], ["body_fat_pct", "body_fat_source", "body_fat_measured_at"],
        ["target_ml", "target_mode"],
    ]
    /// Add-ons that hold an entry per day, meal or list, and how deep the entries lie.
    private static let entryDepth = [
        "watch_activity_history": 1, "apple_sleep_history": 1, "recovery_history": 1, "joint_checkins": 1,
        ScoreGoalHistory.plannedMinutesAddonKey: 1, "meal_rhythm_history": 1, "meal_protocol_overrides": 1,
        "meal_preset_subtitles": 1, "meal_blocks": 2,
    ]

    init(from before: Fields, to after: Fields) {
        columns = Self.names(from: before, to: after) { _ in 0 }.filter { $0 != "addons" }
        addons = Self.names(from: before["addons"]?.objectValue ?? [:], to: after["addons"]?.objectValue ?? [:]) {
            Self.entryDepth[$0] ?? 0
        }
    }

    private init(_ one: RowChanges, _ other: RowChanges) {
        columns = Set(one.columns).union(other.columns).sorted()
        addons = Set(one.addons).union(other.addons).sorted()
    }

    func joined(with other: RowChanges) -> RowChanges { RowChanges(self, other) }

    /// What a save of `row` puts into the row the server holds: the changed columns, and the server's add-ons with only
    /// the changed ones laid over them.
    func values(of row: Fields, over stored: Fields) -> Fields {
        // A column this build leaves out when it is empty was emptied.
        var values = Dictionary(uniqueKeysWithValues: columns.map { ($0, row[$0] ?? .null) })
        guard !addons.isEmpty, let mine = row["addons"]?.objectValue else { return values }
        var merged = stored
        for name in addons {
            let (key, entry) = Self.split(name)
            guard let value = mine[key] else { merged[key] = nil; continue }
            merged[key] = switch key {
            case WearableWorkoutLinking.separationsKey: Self.union(merged[key], value)
            case EatingTime.key: EatingTime.stored(EatingTime.joinEatingTimes(merged[key], value))
            default: Self.lay(value, over: merged[key], at: entry, depth: Self.entryDepth[key] ?? 0)
            }
        }
        values["addons"] = .object(merged)
        return values
    }

    private static func names(from before: Fields, to after: Fields, depth: (String) -> Int) -> [String] {
        var names = Set(Set(before.keys).union(after.keys).flatMap { key in
            changedEntries(from: before[key], to: after[key], depth: depth(key)).map { $0.isEmpty ? key : "\(key)/\($0)" }
        })
        for group in savedTogether where !names.isDisjoint(with: group) { names.formUnion(group) }
        return names.sorted()
    }

    private static func changedEntries(from before: JSONValue?, to after: JSONValue?, depth: Int) -> [String] {
        if before == after { return [] }
        guard depth > 0, after != nil, let old = entries(of: before), let now = entries(of: after) else { return [""] }
        let was = Dictionary(uniqueKeysWithValues: old), stands = Dictionary(uniqueKeysWithValues: now)
        return Set(was.keys).union(stands.keys).flatMap { name in
            changedEntries(from: was[name], to: stands[name], depth: depth - 1).map { $0.isEmpty ? name : "\(name)/\($0)" }
        }
    }

    /// The entries of a value by name: an object's members, or a list's rows by their day or id. Nil: it is one thing.
    private static func entries(of value: JSONValue?) -> [(String, JSONValue)]? {
        switch value {
        case nil: return []
        case .object(let members): return members.map { ($0.key, $0.value) }
        case .array(let rows):
            let named = rows.compactMap { row in
                (row.objectValue?["date"] ?? row.objectValue?["id"])?.stringValue.map { ($0, row) }
            }
            return Set(named.map(\.0)).count == rows.count ? named : nil
        default: return nil
        }
    }

    /// The stored value with one changed entry of this phone's value laid over it. Where nothing is stored it goes whole.
    private static func lay(_ mine: JSONValue, over stored: JSONValue?, at name: String, depth: Int) -> JSONValue {
        guard !name.isEmpty, stored != nil, var rows = entries(of: stored), let own = entries(of: mine) else { return mine }
        let (entry, rest) = depth > 1 ? split(name) : (name, "")
        let index = rows.firstIndex { $0.0 == entry }
        if let value = own.first(where: { $0.0 == entry })?.1 {
            let laid = lay(value, over: index.map { rows[$0].1 }, at: rest, depth: depth - 1)
            if let index { rows[index].1 = laid } else { rows.append((entry, laid)) }
        } else if let index {
            rows.remove(at: index)
        }
        guard case .array = mine else { return .object(Dictionary(uniqueKeysWithValues: rows)) }
        if rows.allSatisfy({ $0.1.objectValue?["date"] != nil }) { rows.sort { $0.0 < $1.0 } }
        return .array(rows.map(\.1))
    }

    /// No client ever takes a separation back, so each recording stays apart from the workouts either copy names.
    private static func union(_ stored: JSONValue?, _ mine: JSONValue) -> JSONValue {
        guard let stored = stored?.objectValue, let mine = mine.objectValue else { return mine }
        return .object(stored.merging(mine) { one, other in
            let sessions = ((one.arrayValue ?? []) + (other.arrayValue ?? [])).compactMap(\.stringValue)
            return .array(Set(sessions).sorted().map { .string($0) })
        })
    }

    private static func split(_ name: String) -> (String, String) {
        guard let end = name.firstIndex(of: "/") else { return (name, "") }
        return (String(name[..<end]), String(name[name.index(after: end)...]))
    }
}

extension OfflineOperation {
    /// A save of a row that all devices of a person share. Only what differs from `before` is sent.
    static func change<Row: Encodable & Sendable>(
        _ row: Row, from before: Row, table: String, surfacePermanentFailure: Bool = true
    ) throws -> OfflineOperation {
        var write = try upsert(row, table: table, onConflict: "user_id", surfacePermanentFailure: surfacePermanentFailure)
        let old = try upsert(before, table: table, onConflict: nil)
        write.changes = try RowChanges(from: old.fields(), to: write.fields())
        return write
    }

    func fields() throws -> RowChanges.Fields {
        guard let payload else { throw APEXServiceError.invalidOfflineOperation }
        return try JSONDecoder().decode(RowChanges.Fields.self, from: payload)
    }

    /// The row as the server will hold it after this save. A save from an older build is the whole row.
    func row<Row: Codable>(over held: Row?) throws -> Row {
        let row = try held.map { try fields(over: JSONDecoder().decode(RowChanges.Fields.self, from: Self.encoded($0))) } ?? fields()
        return try JSONDecoder().decode(Row.self, from: Self.encoded(row))
    }

    private func fields(over stored: RowChanges.Fields) throws -> RowChanges.Fields {
        let row = try fields()
        guard let changes else { return row }
        return stored.merging(changes.values(of: row, over: stored["addons"]?.objectValue ?? [:])) { $1 }
    }

    /// This save and an earlier one of the same row as one. Its row may have been read anew since and lack what the
    /// earlier one changed.
    func joined(over earlier: OfflineOperation) throws -> OfflineOperation {
        guard let changes else { return self }
        var joined = self
        joined.payload = try Self.encoded(fields(over: earlier.fields()))
        joined.changes = earlier.changes?.joined(with: changes)
        return joined
    }
}
