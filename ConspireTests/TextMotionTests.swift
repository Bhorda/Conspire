//
//  TextMotionTests.swift
//  ConspireTests
//

import AppKit
import Foundation
import Testing
@testable import Conspire

struct TextMotionTests {
    private let line = "Fatigue can go, you've hit a wall."

    private var text: NSString { line as NSString }
    private func offset(of needle: String) -> Int {
        (line as NSString).range(of: needle).location
    }

    @Test func charactersStepOneAtATime() {
        #expect(TextMotion.characterAfter(0, in: text) == 1)
        #expect(TextMotion.characterBefore(1, in: text) == 0)
    }

    @Test func theEndsHold() {
        #expect(TextMotion.characterBefore(0, in: text) == 0)
        #expect(TextMotion.characterAfter(text.length, in: text) == text.length)
        #expect(TextMotion.wordBefore(0, in: text) == 0)
        #expect(TextMotion.wordAfter(text.length, in: text) == text.length)
    }

    /// One keypress should move one thing you can see, not one UTF-16 unit.
    @Test func aCharacterIsWhatIsDrawnNotWhatIsStored() {
        let emoji = "a😮‍💨b" as NSString

        let past = TextMotion.characterAfter(1, in: emoji)

        #expect(past == emoji.length - 1, "the whole emoji should be stepped over at once")
        #expect(TextMotion.characterBefore(past, in: emoji) == 1)
    }

    @Test func forwardAWordLandsOnTheNextWord() {
        #expect(TextMotion.wordAfter(0, in: text) == offset(of: "can"))
        #expect(TextMotion.wordAfter(offset(of: "can"), in: text) == offset(of: "go"))
    }

    /// Punctuation between words is stepped over rather than stopped on.
    @Test func punctuationIsNotAWord() {
        #expect(TextMotion.wordAfter(offset(of: "go"), in: text) == offset(of: "you've"))
    }

    @Test func anApostropheKeepsAWordWhole() {
        #expect(TextMotion.wordAfter(offset(of: "you've"), in: text) == offset(of: "hit"))
    }

    @Test func backAWordGoesToTheStartOfTheOneYouAreIn() {
        let middleOfWall = offset(of: "wall") + 2

        #expect(TextMotion.wordBefore(middleOfWall, in: text) == offset(of: "wall"))
        #expect(TextMotion.wordBefore(offset(of: "wall"), in: text) == offset(of: "a wall"))
    }
}

struct SentenceScannerTests {
    /// Shaped like what comes out of a meeting recording: a speaker line, a
    /// timestamp, then the answer.
    private let transcript = """
        Searle, Benjamin   0:24
        As a reminder, you may stop. That is also fine.

        Participant   0:47
        Thanks. Thank you.
        """

    private var text: NSString { transcript as NSString }
    private func offset(of needle: String) -> Int {
        (transcript as NSString).range(of: needle).location
    }
    private func string(_ range: NSRange?) -> String? {
        guard let range else { return nil }
        return (transcript as NSString).substring(with: range)
    }

    @Test func aSentenceIsFoundFromAnywhereInsideIt() {
        let inside = offset(of: "you may stop")

        #expect(string(SentenceScanner.current(at: inside, in: text))
            == "As a reminder, you may stop.")
    }

    /// The line above an answer is a speaker and a timestamp. Letting a
    /// sentence run back into it would make "select this sentence" grab the
    /// speaker's name every single time.
    @Test func aLineIsAHardBoundary() {
        let inside = offset(of: "As a reminder")

        let sentence = try? #require(SentenceScanner.current(at: inside, in: text))
        #expect(string(sentence)?.contains("Searle") == false)
        #expect(string(sentence)?.hasPrefix("As a reminder") == true)
    }

    @Test func aSpeakerLineIsItsOwnSentence() {
        #expect(string(SentenceScanner.current(at: 0, in: text)) == "Searle, Benjamin   0:24")
    }

    @Test func theNextSentenceIsTheOneAfterTheFullStop() {
        let inside = offset(of: "As a reminder")

        #expect(string(SentenceScanner.next(after: inside, in: text)) == "That is also fine.")
    }

    @Test func theNextSentenceCrossesOntoTheFollowingLine() {
        let inside = offset(of: "That is also fine")

        #expect(string(SentenceScanner.next(after: inside, in: text)) == "Participant   0:47")
    }

    @Test func thePreviousSentenceCrossesBack() {
        let inside = offset(of: "Thanks.")

        #expect(string(SentenceScanner.previous(before: inside, in: text)) == "Participant   0:47")
    }

    @Test func thePreviousSentenceOnTheSameLine() {
        let inside = offset(of: "Thank you")

        #expect(string(SentenceScanner.previous(before: inside, in: text)) == "Thanks.")
    }

    /// An answer that simply stops, which is most of them.
    @Test func textWithNoFullStopIsStillASentence() throws {
        let trailing = "Yeah, I suppose so" as NSString

        let found = try #require(SentenceScanner.current(at: 4, in: trailing))

        #expect(trailing.substring(with: found) == "Yeah, I suppose so")
    }

    @Test func aQuotedSentenceKeepsItsClosingMark() {
        let quoted = "He said \"it is a wall.\" Then he stopped." as NSString
        let found = SentenceScanner.current(at: 2, in: quoted)

        #expect(quoted.substring(with: found!) == "He said \"it is a wall.\"")
    }

    @Test func nothingToScanIsNotACrash() {
        #expect(SentenceScanner.current(at: 0, in: "" as NSString) == nil)
        #expect(SentenceScanner.next(after: 0, in: "" as NSString) == nil)
        #expect(SentenceScanner.previous(before: 0, in: "" as NSString) == nil)
    }

    /// The end of the document is where "next" runs out, rather than wrapping
    /// or returning the same sentence for ever.
    @Test func thereIsNothingAfterTheLastSentence() {
        let last = offset(of: "Thank you")

        #expect(SentenceScanner.next(after: last, in: text) == nil)
    }
}

/// Where `n` and `m` put the cursor, which is not the same question as where a
/// sentence starts and ends: pressing a key twice has to get you somewhere.
struct SentenceCaretTests {
    private let line = "One thing. Then another. And a third."
    private var text: NSString { line as NSString }
    private func offset(of needle: String) -> Int {
        (line as NSString).range(of: needle).location
    }

    @Test func backGoesToTheStartOfTheSentenceYouAreIn() {
        let inside = offset(of: "another")

        #expect(SentenceScanner.startFrom(inside, in: text) == offset(of: "Then"))
    }

    /// Already at the start, so the key walks on back rather than sticking.
    @Test func backAgainGoesToTheSentenceBefore() {
        let start = offset(of: "Then")

        #expect(SentenceScanner.startFrom(start, in: text) == 0)
    }

    @Test func forwardGoesToTheEndOfTheSentenceYouAreIn() {
        let inside = offset(of: "thing")
        let end = offset(of: "Then") - 1 // the space after the full stop

        #expect(SentenceScanner.endFrom(inside, in: text) == end)
    }

    @Test func forwardAgainGoesToTheEndOfTheNext() throws {
        let inside = offset(of: "thing")
        let first = try #require(SentenceScanner.endFrom(inside, in: text))

        let second = try #require(SentenceScanner.endFrom(first, in: text))

        #expect(second == offset(of: "And") - 1)
    }

    @Test func theEndsHold() {
        #expect(SentenceScanner.startFrom(0, in: text) == 0)
        #expect(SentenceScanner.endFrom(text.length, in: text) == text.length)
    }
}

struct CodeHierarchyTests {
    private func code(_ name: String, _ id: UUID, parent: UUID? = nil, count: Int = 0) -> CodeEntry {
        CodeEntry(id: id, text: name, colourIndex: 0, excerptCount: count, parentID: parent)
    }

    @Test func codesWithNoParentAreAllAtTheTop() {
        let tree = CodeHierarchy.tree(of: [
            code("one", UUID()), code("two", UUID()),
        ])

        #expect(tree.count == 2)
        #expect(tree.allSatisfy { $0.children.isEmpty })
    }

    @Test func aCodeUnderAnotherIsItsChild() throws {
        let theme = UUID()
        let tree = CodeHierarchy.tree(of: [
            code("fatigue", theme),
            code("brick wall", UUID(), parent: theme),
        ])

        #expect(tree.count == 1)
        let root = try #require(tree.first)
        #expect(root.children.map(\.code.text) == ["brick wall"])
    }

    /// A theme's own count is usually nothing — the quotes are on the codes
    /// under it — so the number worth showing is the one rolled up.
    @Test func aParentCountsWhatIsBeneathIt() throws {
        let theme = UUID()
        let middle = UUID()
        let tree = CodeHierarchy.tree(of: [
            code("fatigue", theme, count: 1),
            code("pacing", middle, parent: theme, count: 2),
            code("naps", UUID(), parent: middle, count: 4),
        ])

        let root = try #require(tree.first)

        #expect(root.code.excerptCount == 1, "its own excerpts are still its own")
        #expect(root.totalExcerptCount == 7)
    }

    /// Deleting a parent leaves its children pointing at nothing. They belong
    /// at the top, not nowhere — otherwise they vanish from the codebook while
    /// still carrying every excerpt they ever had.
    @Test func aCodeWhoseParentIsGoneComesBackToTheTop() {
        let tree = CodeHierarchy.tree(of: [code("orphan", UUID(), parent: UUID())])

        #expect(tree.count == 1)
    }

    @Test func aCodeThatIsItsOwnParentIsJustACode() {
        let id = UUID()
        let tree = CodeHierarchy.tree(of: [code("self", id, parent: id)])

        #expect(tree.count == 1)
        #expect(tree.first?.children.isEmpty == true)
    }

    /// The one that would hang the sidebar: two codes each claiming the other.
    @Test func aLoopDoesNotRecurseForEver() {
        let first = UUID()
        let second = UUID()
        let tree = CodeHierarchy.tree(of: [
            code("first", first, parent: second),
            code("second", second, parent: first),
        ])

        #expect(tree.count == 2, "both are treated as top-level rather than nested")
    }

    @Test func movingACodeUnderItselfWouldCycle() {
        let id = UUID()
        let codes = [code("one", id)]

        #expect(CodeHierarchy.wouldCycle(moving: id, under: id, in: codes))
    }

    @Test func movingAParentUnderItsOwnChildWouldCycle() {
        let parent = UUID()
        let child = UUID()
        let codes = [code("parent", parent), code("child", child, parent: parent)]

        #expect(CodeHierarchy.wouldCycle(moving: parent, under: child, in: codes))
        #expect(CodeHierarchy.wouldCycle(moving: child, under: parent, in: codes) == false)
    }

    @Test func movingAcrossTheTreeIsFine() {
        let a = UUID()
        let b = UUID()
        let codes = [code("a", a), code("b", b)]

        #expect(CodeHierarchy.wouldCycle(moving: a, under: b, in: codes) == false)
    }
}

/// Holding a line in the middle of the window.
struct TypewriterScrollTests {
    @Test func paddingIsHalfTheWindowAtEachEnd() {
        #expect(TypewriterScroll.padding(forVisibleHeight: 800, resting: 8, anchor: 0.5) == 400)
    }

    /// A window shorter than the resting padding should not shrink it.
    @Test func aTinyWindowKeepsTheRestingPadding() {
        #expect(TypewriterScroll.padding(forVisibleHeight: 10, resting: 8) == 8)
        #expect(TypewriterScroll.padding(forVisibleHeight: 0, resting: 8) == 8)
    }

    @Test func aLineInTheMiddleOfALongDocumentIsCentred() {
        let y = TypewriterScroll.offset(
            caretMiddle: 1000, viewportHeight: 600, documentHeight: 5000, anchor: 0.5
        )

        #expect(y == 700, "the line sits 300 below the top of a 600-tall window")
    }

    /// At the very top there is nothing above to scroll away, so the answer is
    /// as close as it gets rather than a negative offset.
    @Test func theTopOfTheDocumentHolds() {
        let y = TypewriterScroll.offset(
            caretMiddle: 20, viewportHeight: 600, documentHeight: 5000, anchor: 0.5
        )

        #expect(y == 0)
    }

    @Test func theBottomOfTheDocumentHolds() {
        let y = TypewriterScroll.offset(
            caretMiddle: 4990, viewportHeight: 600, documentHeight: 5000, anchor: 0.5
        )

        #expect(y == 4400, "scrolled to the last full window, not past the end")
    }

    /// A document shorter than the window cannot scroll at all.
    @Test func aShortDocumentDoesNotMove() {
        let y = TypewriterScroll.offset(
            caretMiddle: 100, viewportHeight: 600, documentHeight: 200, anchor: 0.5
        )

        #expect(y == 0)
    }

    /// With the bar floating over the top of the window, the line is centred
    /// in what can be seen rather than in the window — otherwise every line
    /// you read sits half a bar too high.
    @Test func theFloatingBarIsAllowedFor() {
        let plain = TypewriterScroll.offset(
            caretMiddle: 1000, viewportHeight: 600, documentHeight: 5000, anchor: 0.5
        )
        let underABar = TypewriterScroll.offset(
            caretMiddle: 1000, viewportHeight: 600, documentHeight: 5000, topInset: 80, anchor: 0.5
        )

        #expect(plain == 700)
        #expect(underABar == 660, "the clear band is 520 tall, so its middle is 260 down")
    }

    /// The text scrolls under the bar, so the top of the document sits at
    /// minus the inset rather than at zero.
    @Test func theTopAllowsForTheBarToo() {
        let y = TypewriterScroll.offset(
            caretMiddle: 10, viewportHeight: 600, documentHeight: 5000, topInset: 80, anchor: 0.5
        )

        #expect(y == -80)
    }

    /// A line held above the middle needs more room beneath it than above, so
    /// the padding follows whichever end is further.
    @Test func anOffCentreLineAsksForMorePadding() {
        let centred = TypewriterScroll.padding(forVisibleHeight: 800, resting: 8, anchor: 0.5)
        let high = TypewriterScroll.padding(forVisibleHeight: 800, resting: 8, anchor: 0.3)

        #expect(centred == 400)
        #expect(high == 560, "70% of the window has to fit below the line")
    }

    /// The whole point of the anchor: the same line, held higher, means the
    /// page is scrolled further down.
    @Test func aHigherAnchorScrollsFurther() {
        let centred = TypewriterScroll.offset(
            caretMiddle: 1000, viewportHeight: 600, documentHeight: 5000, anchor: 0.5
        )
        let high = TypewriterScroll.offset(
            caretMiddle: 1000, viewportHeight: 600, documentHeight: 5000, anchor: 0.3
        )

        #expect(centred == 700)
        #expect(high == 820, "the line sits 180 below the top instead of 300")
    }

    @Test func theDefaultSitsAboveTheMiddle() {
        #expect(TypewriterScroll.defaultAnchor < 0.5)
        #expect(TypewriterScroll.anchorRange.contains(TypewriterScroll.defaultAnchor))
    }
}

/// The page closing the distance to where the cursor wants it.
struct ChaseTests {
    @Test func itMovesTowardsTheTarget() {
        let next = TypewriterScroll.chased(from: 0, to: 100, over: 1.0 / 60)

        #expect(next > 0)
        #expect(next < 100)
    }

    /// Exponential easing never passes the thing it is chasing, however long
    /// the frame — which is what makes a dropped frame harmless rather than a
    /// visible overshoot.
    @Test func itNeverOvershoots() {
        for elapsed in [1.0 / 120, 1.0 / 60, 1.0 / 20, 0.5, 5.0] {
            let up = TypewriterScroll.chased(from: 0, to: 100, over: elapsed)
            let down = TypewriterScroll.chased(from: 100, to: 0, over: elapsed)
            #expect(up <= 100 && up >= 0)
            #expect(down >= 0 && down <= 100)
        }
    }

    /// The same journey takes the same time at 60Hz and at 120, so the display
    /// the reader happens to own does not change how the page feels.
    @Test func itDoesNotDependOnTheFrameRate() {
        var slow: CGFloat = 0
        for _ in 0..<30 { slow = TypewriterScroll.chased(from: slow, to: 100, over: 1.0 / 60) }

        var fast: CGFloat = 0
        for _ in 0..<60 { fast = TypewriterScroll.chased(from: fast, to: 100, over: 1.0 / 120) }

        #expect(abs(slow - fast) < 0.5)
    }

    /// Half a second should be most of the way there: a chase that has not
    /// arrived by then reads as the page lagging rather than following.
    @Test func itSettlesPromptly() {
        var y: CGFloat = 0
        for _ in 0..<30 { y = TypewriterScroll.chased(from: y, to: 100, over: 1.0 / 60) }

        #expect(y > 98)
    }

    @Test func aStandingStillChangesNothing() {
        #expect(TypewriterScroll.chased(from: 40, to: 100, over: 0) == 40)
    }
}

struct ReaderTypographyTests {
    @Test func theSystemFacesAreAlwaysThere() {
        #expect(ReaderTypeface.system.isAvailable)
        #expect(ReaderTypeface.serif.isAvailable)
        #expect(ReaderTypeface.mono.isAvailable)
        #expect(ReaderTypeface.available.contains(.system))
    }

    @Test func eachFaceGivesAFontOfTheSizeAskedFor() {
        for face in ReaderTypeface.allCases {
            #expect(face.font(ofSize: 18).pointSize == 18)
        }
    }

    /// Three distinct faces, or the picker is a lie.
    @Test func theSystemFacesAreNotAllTheSameFont() {
        let system = ReaderTypeface.system.font(ofSize: 14).fontName
        let serif = ReaderTypeface.serif.font(ofSize: 14).fontName
        let mono = ReaderTypeface.mono.font(ofSize: 14).fontName

        #expect(system != serif)
        #expect(system != mono)
        #expect(serif != mono)
    }

    /// A face that is not installed falls back rather than returning nothing,
    /// so a stored setting from another machine cannot leave a blank page.
    @Test func anAbsentFaceStillDraws() {
        #expect(ReaderTypeface.hyperlegible.font(ofSize: 14).pointSize == 14)
    }

    @Test func theAttributesCarryTheSettings() throws {
        let typography = ReaderTypography(
            face: .mono, size: 19, lineSpacing: 1.8, letterSpacing: 0.6
        )
        let attributes = typography.attributes()

        let font = try #require(attributes[.font] as? NSFont)
        let paragraph = try #require(attributes[.paragraphStyle] as? NSParagraphStyle)

        #expect(font.pointSize == 19)
        #expect(paragraph.lineHeightMultiple == 1.8)
        #expect(attributes[.kern] as? CGFloat == 0.6)
    }

    /// Setting kerning to zero switches off the font's own pair kerning, which
    /// is not what "no extra tracking" should mean — so it is left out.
    @Test func noLetterSpacingMeansNoKernAttributeAtAll() {
        let attributes = ReaderTypography(letterSpacing: 0).attributes()

        #expect(attributes[.kern] == nil)
    }

    /// The paragraph gap opens up with the type, or it stops reading as a gap.
    @Test func paragraphSpacingFollowsTheSize() throws {
        let small = try #require(
            ReaderTypography(size: 12).attributes()[.paragraphStyle] as? NSParagraphStyle
        )
        let large = try #require(
            ReaderTypography(size: 22).attributes()[.paragraphStyle] as? NSParagraphStyle
        )

        #expect(large.paragraphSpacing > small.paragraphSpacing)
    }

    @Test func onlyRealChangesCountAsChanges() {
        let one = ReaderTypography(face: .serif, size: 16)
        var two = one
        #expect(one.identity == two.identity)

        two.lineSpacing += 0.1
        #expect(one.identity != two.identity)
    }
}

/// How the reader marks the page.
///
/// On the main actor: resolving a dynamic colour means making an appearance
/// current for the duration, which is drawing state and belongs to the main
/// thread. Run in parallel with the rest of the suite it is both illegal and
/// a race, since two tests swapping the current appearance would read each
/// other's.
@MainActor
struct ReaderMarksTests {
    /// The marks and the excerpt tint are all the same neutral white, so the
    /// only thing telling them apart is strength. If this order ever breaks, a
    /// selection starts looking like a coded span, or the line you are on does.
    @Test func marksStayLegible() {
        #expect(ReaderMarks.lineAnchorAlpha < CGFloat(WhiteboardStyle.codeTintBase))
        #expect(ReaderMarks.selectionAlpha > CGFloat(WhiteboardStyle.codeTintCeiling))
        #expect(ReaderMarks.cursorAlpha > ReaderMarks.selectionAlpha)
    }

    /// White over a dark page, black over a light one. Translucent white on
    /// white would be no mark at all.
    @Test func theInkFollowsTheAppearance() throws {
        let ink = ReaderMarks.ink(1)

        let dark = try #require(
            NSAppearance(named: .darkAqua).flatMap {
                var resolved: NSColor?
                $0.performAsCurrentDrawingAppearance { resolved = ink.usingColorSpace(.sRGB) }
                return resolved
            }
        )
        let light = try #require(
            NSAppearance(named: .aqua).flatMap {
                var resolved: NSColor?
                $0.performAsCurrentDrawingAppearance { resolved = ink.usingColorSpace(.sRGB) }
                return resolved
            }
        )

        #expect(dark.brightnessComponent > 0.9)
        #expect(light.brightnessComponent < 0.1)
    }

    @Test func theAlphaIsCarriedThrough() throws {
        let faint = ReaderMarks.ink(0.2)
        var resolved: NSColor?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            resolved = faint.usingColorSpace(.sRGB)
        }

        #expect(try #require(resolved).alphaComponent == 0.2)
    }
}

/// The band the marks are drawn on: as tall as the letters, not as tall as
/// the line they sit in.
struct CharacterBandTests {
    private let font = NSFont.systemFont(ofSize: 14)

    @Test func theBandIsTheAscenderPlusTheDescender() {
        let height = ReaderMarks.characterHeight(of: font)

        #expect(height == font.ascender - font.descender)
        #expect(height > 0)
    }

    /// The point of the change. Opening the lines out makes the line box
    /// taller; it must not make the cursor taller, or the cursor stops being
    /// the size of the character it is standing on.
    @Test func lineSpacingDoesNotChangeIt() {
        var tight = ReaderTypography(size: 14, lineSpacing: 1.0)
        var loose = ReaderTypography(size: 14, lineSpacing: 2.2)
        tight.face = .system
        loose.face = .system

        #expect(
            ReaderMarks.characterHeight(of: tight.font)
                == ReaderMarks.characterHeight(of: loose.font)
        )
    }

    /// Bigger type does, though — it is the letters that are being measured.
    @Test func theTypeSizeDoesChangeIt() {
        let small = ReaderMarks.characterHeight(of: .systemFont(ofSize: 11))
        let large = ReaderMarks.characterHeight(of: .systemFont(ofSize: 24))

        #expect(large > small)
    }

    /// The band hangs from the baseline: the ascender above it, the descender
    /// below. Everything drawn this way lines up with everything else drawn
    /// this way, whatever line it is on.
    @Test func theBandHangsFromTheBaseline() {
        let band = ReaderMarks.characterBand(x: 0, width: 100, baseline: 500, font: font)

        #expect(band.minY == 500 - font.ascender)
        #expect(band.maxY == 500 - font.descender)
        #expect(band.contains(NSPoint(x: 50, y: 499)), "the baseline is inside the band")
    }

    @Test func twoLinesGetTheSameHeight() {
        let first = ReaderMarks.characterBand(x: 0, width: 10, baseline: 100, font: font)
        let second = ReaderMarks.characterBand(x: 0, width: 10, baseline: 340, font: font)

        #expect(first.height == second.height)
    }
}
