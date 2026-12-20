import Foundation

/// What the editor offers when a chapter opens.
public struct CopyOffer: Equatable, Sendable {
    /// The newest stored copy that differs from the service draft.
    public let copy: LocalDraft?
    /// Other differing copies still waiting, offered after this one is settled.
    public let waiting: Int
    /// Stored copies that could not be opened; they are kept for another try.
    public let unreadable: Int

    public static let none = CopyOffer(copy: nil, waiting: 0, unreadable: 0)
}

extension ChapterSaver {
    /// Copies unsaved text to the device, or clears the copy when nothing is unsaved.
    public func persistLocal() {
        localTimer?.cancel()
        localTimer = nil
        guard let store else { return }
        if hasChanges {
            store.save(LocalDraft(title: text.title, body: text.body, baseUpdatedAt: conflictBase,
                                  storedAt: now()), as: key.primary)
        } else {
            store.remove(key.primary)
        }
    }

    /// Gathers the stored copies when the chapter opens (and on Try again):
    ///
    /// - copies that differ from the service draft move to the offered
    ///   slots, newest first, so new typing cannot overwrite them; none is
    ///   dropped, the writer settles them one at a time;
    /// - copies equal to the service draft are superseded and removed;
    /// - files that cannot be read are moved aside and kept, never deleted.
    ///
    /// `includingTyping` also gathers the copy written while typing (only
    /// when the chapter opens; later it holds the text in the editor).
    public func takeOfferedCopy(includingTyping: Bool = true) -> CopyOffer {
        guard let store else { return .none }
        let server = EditorText(title: saved.title, body: saved.body)
        var candidates: [(name: String, copy: LocalDraft)] = []
        var unreadable = 0
        var freeUnreadable = key.unreadableSlots.filter { store.read($0) == .missing }
        // Read every slot first, so a file moved aside is not counted twice.
        let reads = key.allSlots
            .filter { includingTyping || $0 != key.primary }
            .map { ($0, store.read($0)) }
        for (name, read) in reads {
            switch read {
            case .missing:
                continue
            case .unreadable:
                unreadable += 1
                // Keep it, out of the way of new typing and new offers.
                if !key.unreadableSlots.contains(name), let slot = freeUnreadable.first,
                   store.move(name, to: slot) {
                    freeUnreadable.removeFirst()
                }
            case .copy(let copy):
                if copy.differs(from: server) {
                    candidates.append((name, copy))
                } else {
                    store.remove(name)
                }
            }
        }
        let ordered = candidates.sorted { $0.copy.storedAt > $1.copy.storedAt }
        place(ordered, in: store)
        return CopyOffer(copy: ordered.first?.copy, waiting: max(ordered.count - 1, 0), unreadable: unreadable)
    }

    /// Puts the differing copies in the offered slots, newest first. A source
    /// is removed only when its copy is safely in an offered slot.
    private func place(_ ordered: [(name: String, copy: LocalDraft)], in store: any DraftStore) {
        var placed = Set<String>()
        for (index, candidate) in ordered.prefix(DraftKey.slots).enumerated() {
            let target = key.offered(index)
            if candidate.name == target || store.save(candidate.copy, as: target) {
                placed.insert(target)
            } else {
                placed.insert(candidate.name)
            }
        }
        // A source is removed only when its copy is safely in an offered slot.
        let kept = ordered.dropFirst(DraftKey.slots).map(\.name)
        for candidate in ordered where !placed.contains(candidate.name) && !kept.contains(candidate.name) {
            store.remove(candidate.name)
        }
        if ordered.count < DraftKey.slots {
            for index in ordered.count..<DraftKey.slots where !placed.contains(key.offered(index)) {
                store.remove(key.offered(index))
            }
        }
    }

    /// Keeps the current text as an offered copy (before loading the saved
    /// version), ahead of any copy already waiting.
    public func offerCurrentText() -> LocalDraft? {
        guard hasChanges, let store else { return nil }
        let copy = LocalDraft(title: text.title, body: text.body, baseUpdatedAt: conflictBase, storedAt: now())
        // Shift the waiting copies down a slot so none is overwritten.
        for index in stride(from: DraftKey.slots - 2, through: 0, by: -1)
        where store.read(key.offered(index)) != .missing {
            store.move(key.offered(index), to: key.offered(index + 1))
        }
        store.save(copy, as: key.offered(0))
        return copy
    }

    /// The writer restored or discarded the offered copy; returns the next one waiting.
    public func settleOfferedCopy() -> CopyOffer {
        store?.remove(key.offered(0))
        return takeOfferedCopy(includingTyping: false)
    }
}
