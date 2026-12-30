import Foundation

extension Array where Element == Speaker {
    /// The two HomePods of a stereo pair count as one speaker: each of them plays only its own channel.
    var units: [[Speaker]] {
        reduce(into: [[Speaker]]()) { out, s in
            if !s.pair.isEmpty, let i = out.firstIndex(where: { $0[0].pair == s.pair }) { out[i].append(s) } else { out.append([s]) }
        }
    }
    /// A pair has a name of its own, for example the name of the room.
    var unitName: String { count > 1 && !self[0].pairName.isEmpty ? self[0].pairName : first?.name ?? "" }
}

/// The common volume and the difference of every speaker from it. Volumes go from 0 to 1, times are in seconds.
struct Loudness {
    enum Answer: Equatable {
        case ours                                                    // the speaker only repeats what it was told
        case later                                                   // it was told something a moment ago, so ask again when that has settled
        case changed(common: Double?, tell: [String])                // the new place of the slider, and the other half of a pair
    }
    static let settling = 1.0
    private var offsets = [String: Double](), sent = [String: (level: Double, at: Double, forPair: Bool)](), late = [String: Double]()

    func level(of id: String, common: Double) -> Double { common < 0.005 ? 0 : max(0, min(1, common + (offsets[id] ?? 0))) }

    /// A speaker joins with the volume that it has. The second half of a pair takes the volume of the first one.
    mutating func join(_ id: String, level: Double, common: Double, partner: String?) {
        offsets[id] = partner.map { offsets[$0] ?? 0 } ?? level - common; sent[id] = nil; late[id] = nil
    }
    /// `forPair`: the volume comes from the other half. The answer to it is dropped, or the halves could correct each other for ever if they round differently.
    mutating func sending(_ id: String, _ level: Double, forPair: Bool = false, at now: Double) { sent[id] = (level, now, forPair); late[id] = nil }

    /// Somebody changed the volume on a speaker. If nothing else plays, the slider follows. Otherwise only this speaker gets louder or quieter.
    mutating func heard(_ id: String, _ level: Double, common: Double, unit: [String], playing: [String], at now: Double) -> Answer {
        late[id] = nil
        if let s = sent[id], now - s.at < Self.settling {
            if s.forPair || abs(level - s.level) < 0.02 { return .ours }
            late[id] = level; return .later
        }
        if abs(level - self.level(of: id, common: common)) < 0.005 { return .ours }
        let alone = playing.allSatisfy(unit.contains)
        for i in unit { offsets[i] = alone ? 0 : level - common }
        return .changed(common: alone ? level : nil, tell: unit.filter { $0 != id && playing.contains($0) })
    }
    mutating func takeLate(_ id: String) -> Double? { defer { late[id] = nil }; return late[id] }
}

/// Both halves of a pair may report one touch, and "pause" to Siri may reach several speakers. Only the first report counts.
struct Touches {
    private var last: (id: String, at: Double)?
    mutating func accepts(from id: String, at now: Double) -> Bool {
        if let l = last, l.id != id, now - l.at < 0.7 { return false }
        last = (id, now); return true
    }
}
