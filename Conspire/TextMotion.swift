//
//  TextMotion.swift
//  Conspire
//

import Foundation

/// Moving a cursor through text that cannot be edited.
///
/// Written out rather than handed to AppKit's own `moveLeft:` and friends: in
/// a text view that is selectable but not editable there is no insertion point
/// for those to move, and the arrow keys scroll the view instead. The cursor
/// here is ours, so the motions have to be ours too — which has the happy
/// effect of making them plain functions over a string.
enum TextMotion {
    /// Word characters, for the purposes of "forward a word". Letters and
    /// digits only: an apostrophe inside a word keeps it one word, because
    /// "you've" is not two.
    private static func isWord(_ character: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(character) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
            || scalar == "'" || scalar == "\u{2019}"
    }

    /// One character back, by composed sequence rather than by UTF-16 unit, so
    /// a flag or an accented letter moves once and not twice.
    static func characterBefore(_ offset: Int, in text: NSString) -> Int {
        guard offset > 0 else { return 0 }
        return text.rangeOfComposedCharacterSequence(at: offset - 1).location
    }

    static func characterAfter(_ offset: Int, in text: NSString) -> Int {
        guard offset < text.length else { return text.length }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset))
    }

    /// The start of the next word. From inside a word that means its end and
    /// then on to the next one, which is what "forward a word" means
    /// everywhere else.
    static func wordAfter(_ offset: Int, in text: NSString) -> Int {
        var index = min(max(offset, 0), text.length)
        while index < text.length, isWord(text.character(at: index)) { index += 1 }
        while index < text.length, !isWord(text.character(at: index)) { index += 1 }
        return index
    }

    /// The start of the word before this one — or of this one, when the
    /// cursor is standing in the middle of it.
    static func wordBefore(_ offset: Int, in text: NSString) -> Int {
        var index = min(max(offset, 0), text.length)
        while index > 0, !isWord(text.character(at: index - 1)) { index -= 1 }
        while index > 0, isWord(text.character(at: index - 1)) { index -= 1 }
        return index
    }
}

/// Holding a line in the middle of the window.
///
/// The two sums behind typewriter scrolling, apart from the view that performs
/// them, because both are wrong in ways you only notice at the ends of a
/// document — where there is nothing left to scroll and the honest answer is
/// "as close as this gets".
enum TypewriterScroll {
    /// How quickly the page closes the distance to where the cursor wants it,
    /// per second. Higher is snappier; this settles in about a fifth of a
    /// second.
    ///
    /// A rate rather than a duration, because the page is not playing an
    /// animation — it is chasing a moving target. An animation per keypress is
    /// what made this judder: hold a motion key and each press cancelled a
    /// half-finished slide and started another from wherever it had got to, so
    /// the page lurched at the key repeat rate instead of flowing.
    static let chaseRate: CGFloat = 13

    /// How far, in lines, a move can be and still be worth chasing. Past this
    /// the page cuts: sliding across four hundred lines to a quote somewhere
    /// else in the transcript is a long wait for no information.
    static let animatedLines: CGFloat = 6

    /// One step of the chase.
    ///
    /// Exponential easing: a constant fraction of the remaining distance per
    /// unit time, which never overshoots and does not care what the frame rate
    /// is — the same journey takes the same time at 60Hz and at 120.
    static func chased(
        from current: CGFloat,
        to target: CGFloat,
        over elapsed: TimeInterval,
        rate: CGFloat = chaseRate
    ) -> CGFloat {
        guard elapsed > 0, rate > 0 else { return current }
        let closed = 1 - exp(-rate * CGFloat(elapsed))
        return current + (target - current) * min(max(closed, 0), 1)
    }

    /// How much blank space a document needs above and below so that any line,
    /// the first and the last included, can be brought to the middle.
    ///
    /// Half a viewport at each end. Without it the opening screenful cannot
    /// move at all: there is nothing above the first line to scroll away.
    static func padding(
        forVisibleHeight height: CGFloat,
        resting: CGFloat,
        anchor: CGFloat = defaultAnchor
    ) -> CGFloat {
        // Enough for whichever end needs more: a line held above the middle
        // needs more room beneath it than above.
        max(resting, height * max(anchor, 1 - anchor))
    }

    /// Where down the clear band the line being read sits, as a fraction.
    ///
    /// Not a half. Dead centre looks low, because what you have read is above
    /// the line and what you have not is below it, and the eye wants more of
    /// what is coming than of what is done with.
    static let defaultAnchor: CGFloat = 0.42
    static let anchorRange: ClosedRange<CGFloat> = 0.25...0.6

    /// Where the view should be scrolled to put a line's middle at the middle
    /// of the window — clamped, so a short document is not dragged off its own
    /// end chasing a line that is already as centred as it can be.
    /// `topInset` is the band at the top of the window that something else is
    /// sitting over — the floating bar. Text still scrolls under it, which is
    /// the point of it being glass, but the line being read has to be centred
    /// in what can actually be seen rather than in the window.
    static func offset(
        caretMiddle: CGFloat,
        viewportHeight: CGFloat,
        documentHeight: CGFloat,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 0,
        anchor: CGFloat = defaultAnchor
    ) -> CGFloat {
        let visible = max(viewportHeight - topInset - bottomInset, 1)
        let wanted = caretMiddle - topInset - visible * min(max(anchor, 0), 1)
        let lowest = -topInset
        let highest = max(lowest, documentHeight - viewportHeight + bottomInset)
        return min(max(wanted, lowest), highest)
    }
}

/// Where the sentences are.
///
/// Its own type, over a plain string, so the thing that decides what a
/// sentence is can be argued with and tested without a text view in the way.
///
/// **A line is a hard boundary.** A transcript is full of lines that are not
/// sentences — a speaker's name, a timestamp, an answer that trails off with
/// no full stop at all — and treating those as part of the sentence after them
/// would make "select this sentence" reach up and grab the speaker's name
/// every time. So sentences are found within a line, and never across one.
///
/// It does not know about abbreviations: "Dr. Smith" and "e.g." end a sentence
/// as far as this is concerned. That is wrong, and it is wrong in a way that
/// costs one keypress to correct, which is a better trade than a list of
/// exceptions that is also wrong and harder to predict.
enum SentenceScanner {
    private static let terminators: Set<unichar> = Set(".!?".utf16)
    /// Closing marks that belong to the sentence they follow: a quoted
    /// sentence ends after the quote mark, not before it.
    private static let trailing: Set<unichar> = Set("\"'’”)]}".utf16)

    /// Every sentence on the line that contains this offset, in order.
    static func sentences(onLineContaining offset: Int, in text: NSString) -> [NSRange] {
        guard text.length > 0 else { return [] }
        let clamped = min(max(offset, 0), text.length - 1)
        let line = text.lineRange(for: NSRange(location: clamped, length: 0))
        return sentences(in: line, of: text)
    }

    /// The sentence this offset falls in — or the nearest one on its line,
    /// when the offset is sitting in the whitespace between two.
    static func current(at offset: Int, in text: NSString) -> NSRange? {
        let candidates = sentences(onLineContaining: offset, in: text)
        guard !candidates.isEmpty else { return nil }
        if let containing = candidates.first(where: {
            $0.location <= offset && offset < NSMaxRange($0)
        }) {
            return containing
        }
        // Past the last full stop on the line, or in the space after one.
        return candidates.last { $0.location <= offset } ?? candidates.first
    }

    /// The next sentence, crossing onto later lines when the line runs out.
    static func next(after offset: Int, in text: NSString) -> NSRange? {
        guard let here = current(at: offset, in: text) else { return nil }
        let onThisLine = sentences(onLineContaining: offset, in: text)
        if let following = onThisLine.first(where: { $0.location > here.location }) {
            return following
        }
        return firstSentence(fromLineAfter: NSMaxRange(here), in: text)
    }

    /// The previous sentence, crossing back onto earlier lines likewise.
    static func previous(before offset: Int, in text: NSString) -> NSRange? {
        guard let here = current(at: offset, in: text) else { return nil }
        let onThisLine = sentences(onLineContaining: offset, in: text)
        if let earlier = onThisLine.last(where: { $0.location < here.location }) {
            return earlier
        }
        return lastSentence(fromLineBefore: here.location, in: text)
    }

    /// Where "back a sentence" lands: the start of the sentence the cursor is
    /// in — or, when it is already sitting there, the start of the one before,
    /// so holding the key walks back through the answer rather than sticking.
    static func startFrom(_ offset: Int, in text: NSString) -> Int? {
        guard let here = current(at: offset, in: text) else { return nil }
        if offset > here.location { return here.location }
        return (previous(before: offset, in: text) ?? here).location
    }

    /// And forward: the end of this sentence, then the end of the next.
    static func endFrom(_ offset: Int, in text: NSString) -> Int? {
        guard let here = current(at: offset, in: text) else { return nil }
        if offset < NSMaxRange(here) { return NSMaxRange(here) }
        return NSMaxRange(next(after: offset, in: text) ?? here)
    }

    // MARK: - Working it out

    private static func sentences(in line: NSRange, of text: NSString) -> [NSRange] {
        var found: [NSRange] = []
        var start = line.location
        var index = line.location
        let end = NSMaxRange(line)

        while index < end {
            let character = text.character(at: index)
            if terminators.contains(character) {
                // Take the run of full stops and any closing quote with it.
                var stop = index + 1
                while stop < end,
                      terminators.contains(text.character(at: stop))
                        || trailing.contains(text.character(at: stop)) {
                    stop += 1
                }
                append(NSRange(location: start, length: stop - start), to: &found, in: text)
                start = stop
                index = stop
                continue
            }
            index += 1
        }
        // Whatever is left after the last full stop is a sentence too — an
        // answer that simply stops is the commonest thing in a transcript.
        append(NSRange(location: start, length: end - start), to: &found, in: text)
        return found
    }

    private static func append(_ range: NSRange, to found: inout [NSRange], in text: NSString) {
        guard let tight = DocumentText.tightened(range, in: text as String) else { return }
        found.append(tight)
    }

    private static func firstSentence(fromLineAfter offset: Int, in text: NSString) -> NSRange? {
        var cursor = offset
        while cursor < text.length {
            let line = text.lineRange(for: NSRange(location: cursor, length: 0))
            if line.location >= offset, let first = sentences(in: line, of: text).first {
                return first
            }
            let next = NSMaxRange(line)
            if next <= cursor { return nil }
            cursor = next
        }
        return nil
    }

    private static func lastSentence(fromLineBefore offset: Int, in text: NSString) -> NSRange? {
        var cursor = offset
        while cursor > 0 {
            let line = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            if let last = sentences(in: line, of: text).last, NSMaxRange(last) <= offset {
                return last
            }
            if line.location == 0 { return nil }
            cursor = line.location
        }
        return nil
    }
}
