//
//  ExcerptLayout.swift
//  Conspire
//

import Foundation

/// How overlapping excerpts are arranged, worked out without reference to a
/// text view so it can be reasoned about and tested on its own.
///
/// Both of these exist because one to many is the normal case. A transcript
/// on a first inductive pass has codes lying across each other constantly, and
/// a drawing that cannot say so is a drawing that lies.
enum ExcerptLayout {

    /// Which lane in the gutter each excerpt gets.
    ///
    /// Greedy by start: an excerpt takes the lowest lane whose last excerpt has
    /// already ended, so a document coded once is a single tidy column and only
    /// genuinely overlapping excerpts push outward. Stable, because the order
    /// is settled by start, then length, then id — the gutter must not
    /// reshuffle itself every time something unrelated is added.
    static func lanes(for excerpts: [Excerpt]) -> [UUID: Int] {
        let ordered = excerpts.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.length != $1.length { return $0.length > $1.length }
            return $0.id.uuidString < $1.id.uuidString
        }
        var laneEnds: [Int] = []
        var assigned: [UUID: Int] = [:]

        for excerpt in ordered {
            let end = excerpt.start + excerpt.length
            if let lane = laneEnds.firstIndex(where: { $0 <= excerpt.start }) {
                laneEnds[lane] = end
                assigned[excerpt.id] = lane
            } else {
                laneEnds.append(end)
                assigned[excerpt.id] = laneEnds.count - 1
            }
        }
        return assigned
    }

    static func laneCount(for excerpts: [Excerpt]) -> Int {
        (lanes(for: excerpts).values.max() ?? -1) + 1
    }

    /// Longest first, so painting them in turn leaves the shortest on top.
    ///
    /// Without this, a code covering a whole answer would paint over the one
    /// marking the phrase inside it, and the phrase — the more specific
    /// reading, and usually the more interesting one — would be the one that
    /// disappeared.
    static func paintOrder(_ excerpts: [Excerpt]) -> [Excerpt] {
        excerpts.sorted {
            if $0.length != $1.length { return $0.length > $1.length }
            return $0.start < $1.start
        }
    }

    /// The text's coded stretches, each with how many codes cover it.
    ///
    /// A sweep over the boundaries rather than a count per character: the
    /// answer is a handful of runs, and building it that way costs the same
    /// for a paragraph as for an hour of transcript.
    ///
    /// Depth is what lets the tint stay one colour. Colouring each code's
    /// background separately means the last one drawn wins and the rest become
    /// invisible; a single tint that deepens says "something is here, and more
    /// than one thing" without pretending to say which.
    static func tintRuns(for excerpts: [Excerpt]) -> [(range: NSRange, depth: Int)] {
        guard !excerpts.isEmpty else { return [] }

        var delta: [Int: Int] = [:]
        for excerpt in excerpts where excerpt.length > 0 {
            delta[excerpt.start, default: 0] += 1
            delta[excerpt.start + excerpt.length, default: 0] -= 1
        }
        guard !delta.isEmpty else { return [] }

        var runs: [(range: NSRange, depth: Int)] = []
        var depth = 0
        var previous: Int?

        for boundary in delta.keys.sorted() {
            if let start = previous, depth > 0, boundary > start {
                runs.append((NSRange(location: start, length: boundary - start), depth))
            }
            depth += delta[boundary] ?? 0
            previous = boundary
        }
        return runs
    }
}
