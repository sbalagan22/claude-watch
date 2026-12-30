import Foundation

/// Exactly what installing would do to settings.json, worked out by running
/// the real merge without saving it.
struct HookPlan: Equatable, Sendable {
    enum Kind: Sendable { case add, update, remove }
    struct Change: Equatable, Sendable {
        /// The hook event, or the name of another setting.
        let event: String
        let kind: Kind
        var isHook = true
    }
    struct Line: Equatable, Sendable {
        enum Mark: String, Sendable { case same = " ", added = "+", removed = "-" }
        let mark: Mark
        let text: String
    }

    let changes: [Change]
    /// Every hook Claude Watch uses, including ones already in place.
    let total: Int
    let before: String
    let after: String
    /// A new file has nothing to back up.
    let fileExists: Bool

    var isInstalled: Bool { changes.isEmpty }
    /// Some of our hooks are there, but not all, or not as they should be.
    var isPartial: Bool { !isInstalled && (changes.contains { $0.kind != .add && $0.isHook } || changes.count(where: \.isHook) < total) }

    static func make(_ installer: HookInstaller) throws -> HookPlan {
        let file = installer.settings.resolvingSymlinksInPath()
        let exists = FileManager.default.fileExists(atPath: file.path)
        let data = exists ? try Data(contentsOf: file) : Data()
        let isBlank = String(decoding: data, as: UTF8.self).allSatisfy(\.isWhitespace)
        guard let root = isBlank ? .object([]) : JSON.parse([UInt8](data)) else {
            throw HookInstaller.Failure.unreadable(installer.settings.path)
        }
        guard root.members != nil else { throw HookInstaller.Failure.notAnObject(installer.settings.path) }
        let merged = try installer.merged(into: root)
        return HookPlan(changes: changes(from: root, to: merged), total: installer.desiredGroups.count,
                        before: isBlank ? "" : root.text(indent: "  "), after: merged.text(indent: "  "),
                        fileExists: exists)
    }

    /// Every event that differs, then every setting outside "hooks" that does.
    static func changes(from root: JSON, to merged: JSON) -> [Change] {
        func compare(_ old: [JSON.Member], _ new: [JSON.Member], isHook: Bool) -> [Change] {
            let kept: [Change] = new.compactMap { member in
                let previous = old.first { $0.key == member.key }?.value
                if previous == member.value { return nil }
                // Adding ours beside the user's own hooks is still adding.
                let isUpdate = isHook ? previous.map(mentionsUs) == true : previous != nil
                return Change(event: member.key, kind: isUpdate ? .update : .add, isHook: isHook)
            }
            let gone = old.filter { member in !new.contains { $0.key == member.key } }
            return kept + gone.map { Change(event: $0.key, kind: .remove, isHook: isHook) }
        }
        return compare(root["hooks"]?.members ?? [], merged["hooks"]?.members ?? [], isHook: true)
            + compare((root.members ?? []).filter { $0.key != "hooks" },
                      (merged.members ?? []).filter { $0.key != "hooks" }, isHook: false)
    }

    private static func mentionsUs(_ event: JSON) -> Bool {
        (event.array ?? []).contains { group in
            (group["hooks"]?.array ?? []).contains {
                let command = $0["command"]?.string ?? ""
                return command.contains(HookInstaller.helperName) || command.contains(HookInstaller.legacyScriptName)
            }
        }
    }

    /// The file line by line, as a diff, with a little of what surrounds each change.
    var lines: [Line] {
        let old = before.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let new = after.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var removed = Set<Int>(), added = Set<Int>()
        for change in new.difference(from: before.isEmpty ? [] : old) {
            switch change {
            case .insert(let offset, _, _): added.insert(offset)
            case .remove(let offset, _, _): removed.insert(offset)
            }
        }
        var all: [Line] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if removed.contains(i) { all.append(Line(mark: .removed, text: old[i])); i += 1 }
            else if j < new.count, added.contains(j) { all.append(Line(mark: .added, text: new[j])); j += 1 }
            else if j < new.count { all.append(Line(mark: .same, text: new[j])); i += 1; j += 1 }
            else { break }
        }
        let near = Set(all.indices.filter { all[$0].mark != .same }.flatMap { ($0 - 2)...($0 + 2) })
        var shown: [Line] = []
        for index in all.indices {
            if near.contains(index) { shown.append(all[index]) }
            else if shown.last?.text != "…" { shown.append(Line(mark: .same, text: "…")) }
        }
        return shown
    }

    /// The groups drawn on the Connect screen. An event that is in none of
    /// them still shows, under "Other changes".
    var groups: [(title: String, changes: [Change])] {
        let named = [("Know what’s open", ["SessionStart", "SessionEnd"]),
                     ("Working or done", ["UserPromptSubmit", "Stop", "Interrupt"]),
                     ("Needs you", ["PermissionRequest", "Notification", "PreToolUse", "PostToolUse"]),
                     ("Errors and limits", ["StopFailure"]),
                     ("Cost and usage limits", ["statusLine"])]
        var result = named.map { title, events in (title: title, changes: changes.filter { events.contains($0.event) }) }
        let known = named.flatMap(\.1)
        result.append((title: "Other changes", changes: changes.filter { !known.contains($0.event) }))
        return result.filter { !$0.changes.isEmpty }
    }
}
