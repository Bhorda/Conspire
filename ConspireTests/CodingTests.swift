//
//  CodingTests.swift
//  ConspireTests
//

import Foundation
import SwiftData
import Testing
@testable import Conspire

// MARK: - The drawing maths

struct ExcerptLayoutTests {

    private func excerpt(_ start: Int, _ length: Int, id: UUID = UUID()) -> Excerpt {
        Excerpt(
            id: id,
            documentID: UUID(),
            textResourceID: UUID(),
            start: start,
            length: length,
            quotedText: "",
            memo: nil,
            createdAt: .now
        )
    }

    @Test func excerptsThatDoNotTouchShareOneLane() {
        let items = [excerpt(0, 10), excerpt(20, 10), excerpt(40, 5)]
        let lanes = ExcerptLayout.lanes(for: items)

        #expect(Set(lanes.values) == [0], "a tidy document should be one column")
        #expect(ExcerptLayout.laneCount(for: items) == 1)
    }

    @Test func overlappingExcerptsArePushedOutward() {
        let first = excerpt(0, 20)
        let second = excerpt(10, 20)
        let third = excerpt(15, 20)
        let lanes = ExcerptLayout.lanes(for: [first, second, third])

        #expect(lanes[first.id] == 0)
        #expect(lanes[second.id] == 1)
        #expect(lanes[third.id] == 2)
        #expect(ExcerptLayout.laneCount(for: [first, second, third]) == 3)
    }

    /// The point of the greedy fill: a lane comes back into use as soon as
    /// what was in it has ended, so a long document does not drift rightward.
    @Test func aLaneIsReusedOnceItIsFree() {
        let long = excerpt(0, 100)
        let inner = excerpt(10, 10)
        let later = excerpt(30, 10)
        let lanes = ExcerptLayout.lanes(for: [long, inner, later])

        #expect(lanes[long.id] == 0)
        #expect(lanes[inner.id] == 1)
        #expect(lanes[later.id] == 1, "lane 1 was free again by offset 30")
    }

    /// The gutter must not reshuffle when something unrelated is added.
    @Test func laneAssignmentDoesNotDependOnTheOrderGiven() {
        let items = [excerpt(0, 20), excerpt(10, 20), excerpt(40, 5)]
        let forward = ExcerptLayout.lanes(for: items)
        let backward = ExcerptLayout.lanes(for: items.reversed())

        #expect(forward == backward)
    }

    @Test func oneExcerptIsOneRunOfDepthOne() {
        let runs = ExcerptLayout.tintRuns(for: [excerpt(5, 10)])

        #expect(runs.count == 1)
        #expect(runs[0].range == NSRange(location: 5, length: 10))
        #expect(runs[0].depth == 1)
    }

    /// Where two codes overlap the tint deepens, which is the whole reason
    /// depth is computed rather than just "coded or not".
    @Test func anOverlapBecomesThreeRuns() {
        let runs = ExcerptLayout.tintRuns(for: [excerpt(0, 20), excerpt(10, 20)])

        #expect(runs.count == 3)
        #expect(runs[0].range == NSRange(location: 0, length: 10))
        #expect(runs[0].depth == 1)
        #expect(runs[1].range == NSRange(location: 10, length: 10))
        #expect(runs[1].depth == 2, "the overlap should know it is two deep")
        #expect(runs[2].range == NSRange(location: 20, length: 10))
        #expect(runs[2].depth == 1)
    }

    @Test func twoCodesOnTheSameSpanAreOneRunTwoDeep() {
        let runs = ExcerptLayout.tintRuns(for: [excerpt(4, 6), excerpt(4, 6)])

        #expect(runs.count == 1)
        #expect(runs[0].range == NSRange(location: 4, length: 6))
        #expect(runs[0].depth == 2)
    }

    /// A phrase coded inside a coded answer has to stay visible, so the
    /// shorter one is painted last.
    @Test func theShortestExcerptIsPaintedOnTop() {
        let long = excerpt(0, 100)
        let short = excerpt(10, 5)
        let middle = excerpt(20, 40)

        let order = ExcerptLayout.paintOrder([short, long, middle]).map(\.id)

        #expect(order == [long.id, middle.id, short.id])
    }

    @Test func nothingCodedIsNothingDrawn() {
        #expect(ExcerptLayout.tintRuns(for: []).isEmpty)
        #expect(ExcerptLayout.lanes(for: []).isEmpty)
        #expect(ExcerptLayout.laneCount(for: []) == 0)
    }
}

// MARK: - What a selection becomes

struct SelectionTighteningTests {
    private let text = "Fatigue can go from the feeling\nlike you've hit a brick wall."

    @Test func aDragThatTookASpaceDoesNotKeepIt() {
        let loose = NSRange(location: 7, length: 4) // " can"
        let tight = DocumentText.tightened(loose, in: text)

        #expect(tight == NSRange(location: 8, length: 3))
        #expect((text as NSString).substring(with: tight!) == "can")
    }

    /// A double-click at the end of a line takes the line break with it.
    @Test func aTrailingNewlineIsDropped() {
        let loose = NSRange(location: 24, length: 8) // "feeling\n"
        let tight = try! #require(DocumentText.tightened(loose, in: text))

        #expect((text as NSString).substring(with: tight) == "feeling")
    }

    @Test func aSelectionOfNothingButSpaceIsNotAnExcerpt() {
        #expect(DocumentText.tightened(NSRange(location: 7, length: 1), in: text) == nil)
        #expect(DocumentText.tightened(NSRange(location: 0, length: 0), in: text) == nil)
    }

    @Test func aRangeOffTheEndIsRefusedRatherThanClamped() {
        #expect(DocumentText.tightened(NSRange(location: 0, length: 9_999), in: text) == nil)
        #expect(DocumentText.tightened(NSRange(location: -1, length: 4), in: text) == nil)
    }

    @Test func theBarShowsWhatWillBeStored() {
        let snippet = CodingBar.snippet(of: NSRange(location: 24, length: 12), in: text)

        #expect(snippet == "feeling like", "the newline should read as a space, trimmed")
    }

    @Test func aLongQuoteIsCutWithAnEllipsis() {
        let long = String(repeating: "fatigue ", count: 40)
        let snippet = CodingBar.snippet(of: NSRange(location: 0, length: long.utf16.count), in: long)

        #expect(snippet.count <= 91)
        #expect(snippet.hasSuffix("…"))
    }
}

// MARK: - Coding a document

@MainActor
struct CodingTests {

    private struct Fixture {
        let temp: TemporaryStore
        let documents: DocumentStore
        let documentID: UUID
    }

    private func makeFixture(
        text: String = "Fatigue can go from the feeling like you've hit a brick wall."
    ) throws -> Fixture {
        let temp = try TemporaryStore()
        let documents = DocumentStore()
        documents.configure(context: temp.service.context!)
        documents.setSpace(temp.service.activeSpaceID)
        let id = try #require(documents.importDocument(name: "P2 - JC", text: text))
        documents.open(id: id)
        return Fixture(temp: temp, documents: documents, documentID: id)
    }

    @Test func codingASpanMakesACodeAndAnExcerpt() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents

        let codeID = try #require(
            documents.createCode(
                named: "insurmountable", applyingTo: NSRange(location: 50, length: 10)
            )
        )

        #expect(documents.excerpts.count == 1)
        let excerpt = try #require(documents.excerpts.first)
        #expect(excerpt.textResourceID == codeID)
        #expect(excerpt.quotedText == "brick wall")
        #expect(excerpt.documentID == fixture.documentID)

        let code = try #require(documents.code(withID: codeID))
        #expect(code.text == "insurmountable")
        #expect(code.excerptCount == 1)
        #expect(code.colourIndex < WhiteboardStyle.codeColours.count, "a code made here gets a colour")
    }

    /// One to many, which is the thing this is for.
    @Test func oneSpanTakesSeveralCodes() throws {
        let documents = try makeFixture().documents
        let span = NSRange(location: 50, length: 10)

        documents.createCode(named: "metaphor", applyingTo: span)
        documents.createCode(named: "insurmountable", applyingTo: span)

        #expect(documents.excerpts.count == 2)
        #expect(Set(documents.excerpts.map(\.start)) == [50])
        #expect(documents.excerptsCovering(span).count == 2)
        #expect(documents.codes.filter { $0.excerptCount == 1 }.count == 2)
    }

    /// And the same code twice is a slip, not a second finding.
    @Test func thesameCodeOnTheSameSpanIsNotRecordedTwice() throws {
        let documents = try makeFixture().documents
        let span = NSRange(location: 50, length: 10)
        let codeID = try #require(documents.createCode(named: "metaphor", applyingTo: span))

        let again = documents.apply(codeID: codeID, to: span)

        #expect(documents.excerpts.count == 1)
        #expect(again == documents.excerpts.first?.id)
    }

    /// Different spans of the same code are different findings, though.
    @Test func thesameCodeOnADifferentSpanIsAnotherExcerpt() throws {
        let documents = try makeFixture().documents
        let codeID = try #require(
            documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        )

        documents.apply(codeID: codeID, to: NSRange(location: 0, length: 7))

        #expect(documents.excerpts.count == 2)
        #expect(documents.code(withID: codeID)?.excerptCount == 2)
        #expect(documents.excerpts.map(\.quotedText) == ["Fatigue", "brick wall"])
    }

    @Test func aCodeOfTheSameWordsIsNotMadeTwice() throws {
        let documents = try makeFixture().documents
        let first = documents.createCode(named: "metaphor", applyingTo: NSRange(location: 0, length: 7))
        let second = documents.createCode(
            named: "  Metaphor ", applyingTo: NSRange(location: 50, length: 10)
        )

        #expect(first == second, "case and spacing should not make a second code")
        #expect(documents.codes.filter { $0.text == "metaphor" }.count == 1)
        #expect(documents.excerpts.count == 2)
    }

    @Test func theSelectionIsTrimmedBeforeItIsStored() throws {
        let documents = try makeFixture().documents

        documents.createCode(named: "metaphor", applyingTo: NSRange(location: 49, length: 11))

        let excerpt = try #require(documents.excerpts.first)
        #expect(excerpt.quotedText == "brick wall", "the leading space came along")
        #expect(excerpt.start == 50)
        #expect(excerpt.length == 10)
    }

    @Test func aSelectionOfWhitespaceCodesNothing() throws {
        let documents = try makeFixture().documents

        let codeID = documents.createCode(named: "metaphor", applyingTo: NSRange(location: 7, length: 1))

        #expect(codeID != nil, "the code is still worth making")
        #expect(documents.excerpts.isEmpty, "but there is nothing to attach it to")
    }

    @Test func takingACodeOffLeavesTheOthers() throws {
        let documents = try makeFixture().documents
        let span = NSRange(location: 50, length: 10)
        documents.createCode(named: "metaphor", applyingTo: span)
        documents.createCode(named: "insurmountable", applyingTo: span)
        let doomed = try #require(documents.excerpts.first { 
            documents.code(withID: $0.textResourceID)?.text == "metaphor"
        })

        documents.removeExcerpt(doomed.id)

        #expect(documents.excerpts.count == 1)
        #expect(documents.code(withID: doomed.textResourceID)?.excerptCount == 0)
        #expect(documents.codes.count == 2, "the code itself stays in the codebook")
    }

    @Test func suggestionsPutTheExactMatchFirstAndThenThePrefix() throws {
        let documents = try makeFixture().documents
        for name in ["fatigue in the long term", "fatigue", "accepting fatigue"] {
            documents.createCode(named: name)
        }

        let ranked = documents.suggestions(matching: "fatigue").map(\.text)

        #expect(ranked.first == "fatigue")
        #expect(ranked[1] == "fatigue in the long term", "a prefix beats a mention in the middle")
        #expect(ranked.contains("accepting fatigue"))
    }

    @Test func suggestionsIgnoreCodesThatDoNotMatch() throws {
        let documents = try makeFixture().documents
        documents.createCode(named: "metaphor")
        documents.createCode(named: "pacing")

        #expect(documents.suggestions(matching: "zzz").isEmpty)
        #expect(documents.suggestions(matching: "   ").count == 2, "an empty term is no filter")
    }

    @Test func excerptsCoveringIsAboutTheSelectionNotTheWholeDocument() throws {
        let documents = try makeFixture().documents
        documents.createCode(named: "whole sentence", applyingTo: NSRange(location: 0, length: 61))
        documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))

        let covering = documents.excerptsCovering(NSRange(location: 50, length: 10))

        #expect(covering.count == 2, "a containing excerpt covers the selection too")
        #expect(documents.excerptsCovering(NSRange(location: 0, length: 7)).count == 1)
    }

    @Test func anotherDocumentsExcerptsStayWithIt() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))

        let other = try #require(documents.importDocument(name: "P1 - NZ", text: "a brick wall"))
        documents.open(id: other)

        #expect(documents.excerpts.isEmpty)
        // The codebook is the space's, so it does not empty with the document.
        #expect(documents.codes.contains { $0.text == "metaphor" && $0.excerptCount == 1 })

        documents.open(id: fixture.documentID)
        #expect(documents.excerpts.count == 1)
    }

    /// Closing a document puts down the excerpts, which belong to it — and
    /// keeps the codebook, which does not. On a board there is no open
    /// document at all, and a sidebar reporting no codes there was the bug.
    @Test func closingTheDocumentKeepsTheCodebook() throws {
        let documents = try makeFixture().documents
        documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        documents.selection = NSRange(location: 0, length: 7)

        documents.closeDocument()

        #expect(documents.excerpts.isEmpty)
        #expect(documents.selection == nil)
        #expect(documents.codes.contains { $0.text == "metaphor" })
        #expect(
            documents.codes.first { $0.text == "metaphor" }?.excerptCount == 1,
            "and it still knows how much of the study is under it"
        )
    }

    /// The library keeps its own lists, so coding has to tell it — and a code
    /// made while reading has to show up in the codebook without anything
    /// else happening first.
    @Test func codingReachesTheLibraryWithoutAReload() throws {
        let fixture = try makeFixture()
        let store = fixture.temp.store
        store.loadLibraryForActiveSpace()
        fixture.documents.onExcerptsChanged = {
            store.reloadTextResources()
            store.rebuildExcerptCounts()
        }

        let codeID = try #require(
            fixture.documents.createCode(
                named: "metaphor", applyingTo: NSRange(location: 50, length: 10)
            )
        )

        #expect(
            store.textResources.contains { $0.id == codeID },
            "the codebook should already have it"
        )
        #expect(store.excerptCount(codeID) == 1)

        fixture.documents.removeExcerpt(try #require(fixture.documents.excerpts.first).id)
        #expect(store.excerptCount(codeID) == 0)
    }

    /// A code is a text resource, so it is already in the library and already
    /// draggable onto a board. That is the whole of the round trip.
    @Test func aCodeMadeWhileReadingIsInTheSpaceLibrary() throws {
        let fixture = try makeFixture()
        let codeID = try #require(
            fixture.documents.createCode(
                named: "metaphor", applyingTo: NSRange(location: 50, length: 10)
            )
        )

        fixture.temp.store.loadLibraryForActiveSpace()

        let resource = try #require(fixture.temp.store.textResources.first { $0.id == codeID })
        #expect(resource.text == "metaphor")
        #expect(resource.colour != nil, "and it carries the colour the gutter drew it in")
        #expect(fixture.temp.store.excerptCount(codeID) == 1)
    }

    // MARK: - Finding it again

    @Test func aCodesQuotesComeBackWithTheDocumentTheyAreFrom() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        let codeID = try #require(
            documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        )

        let second = try #require(
            documents.importDocument(name: "A first", text: "Fatigue is a brick wall too.")
        )
        documents.open(id: second)
        documents.apply(codeID: codeID, to: NSRange(location: 0, length: 7))

        let quotes = documents.quotes(ofCode: codeID)

        #expect(quotes.count == 2)
        // Sorted by document, so the list reads as a tour of the study.
        #expect(quotes.map(\.documentName) == ["A first", "P2 - JC"])
        #expect(quotes[0].quotedText == "Fatigue")
        #expect(quotes[0].isInOpenDocument, "the second document is the one open")
        #expect(quotes[1].quotedText == "brick wall")
        #expect(quotes[1].isInOpenDocument == false)
    }

    @Test func aCodeWithNothingUnderItHasNoQuotes() throws {
        let documents = try makeFixture().documents
        let codeID = try #require(documents.createCode(named: "unused"))

        #expect(documents.quotes(ofCode: codeID).isEmpty)
    }

    /// Clicking a quote in the sidebar has to work when it belongs to a
    /// document that is not open.
    @Test func revealingAQuoteOpensItsDocumentFirst() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        let codeID = try #require(
            documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        )
        let second = try #require(documents.importDocument(name: "A first", text: "elsewhere"))
        documents.open(id: second)
        let quote = try #require(documents.quotes(ofCode: codeID).first { !$0.isInOpenDocument })

        documents.reveal(quote)

        #expect(documents.openDocumentID == fixture.documentID)
        #expect(documents.reveal?.range == NSRange(location: 50, length: 10))
    }

    /// Asking for the same words twice still has to move the view, so the
    /// token has to change even when the range does not.
    @Test func revealingTheSameQuoteTwiceIsTwoRequests() throws {
        let documents = try makeFixture().documents
        let codeID = try #require(
            documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        )
        let quote = try #require(documents.quotes(ofCode: codeID).first)

        documents.reveal(quote)
        let first = try #require(documents.reveal)
        documents.reveal(quote)
        let second = try #require(documents.reveal)

        #expect(first.range == second.range)
        #expect(first != second, "the same range twice has to read as a new request")
    }

    @Test func clickingInsideAnExcerptFindsIt() throws {
        let documents = try makeFixture().documents
        documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))

        #expect(documents.excerptsAt(50).count == 1, "the first character is inside")
        #expect(documents.excerptsAt(59).count == 1, "and so is the last")
        #expect(documents.excerptsAt(60).isEmpty, "but the one after the end is not")
        #expect(documents.excerptsAt(49).isEmpty)
    }

    /// Deleting a code cannot leave excerpts pointing at nothing — the gutter
    /// would draw a bar in a colour belonging to no code at all.
    @Test func deletingACodeTakesItsExcerptsWithIt() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        let store = fixture.temp.store
        store.loadLibraryForActiveSpace()
        let codeID = try #require(
            documents.createCode(named: "metaphor", applyingTo: NSRange(location: 50, length: 10))
        )
        documents.createCode(named: "kept", applyingTo: NSRange(location: 0, length: 7))

        store.deleteTextResource(codeID)
        documents.reloadCoding()

        #expect(documents.excerpts.count == 1)
        #expect(documents.excerpts.first?.quotedText == "Fatigue")
        #expect(documents.codes.contains { $0.text == "kept" })
        #expect(documents.codes.contains { $0.text == "metaphor" } == false)
    }

    @Test func theGutterGivesEachExcerptItsCodesColour() throws {
        let documents = try makeFixture().documents
        let span = NSRange(location: 50, length: 10)
        documents.createCode(named: "metaphor", applyingTo: span)
        documents.createCode(named: "insurmountable", applyingTo: span)

        let indices = Dictionary(
            documents.codes.map { ($0.id, $0.colourIndex) }, uniquingKeysWith: { a, _ in a }
        )
        let bars = DocumentTextView.bars(for: documents.excerpts, colourIndices: indices)

        #expect(bars.count == 2)
        #expect(Set(bars.map(\.lane)) == [0, 1], "two codes on one span need two lanes")
        #expect(bars[0].colour != bars[1].colour)
    }
}

/// Tab through the suggestions, and back to your own word.
struct SuggestionCycleTests {
    @Test func tabStartsAtTheFirstSuggestion() {
        #expect(CodingBar.cycled(from: nil, by: 1, count: 3) == 0)
    }

    @Test func shiftTabStartsAtTheLast() {
        #expect(CodingBar.cycled(from: nil, by: -1, count: 3) == 2)
    }

    @Test func itWalksAlong() {
        #expect(CodingBar.cycled(from: 0, by: 1, count: 3) == 1)
        #expect(CodingBar.cycled(from: 2, by: -1, count: 3) == 1)
    }

    /// Off either end is what you typed, not the other end — so the loop goes
    /// through your own word each time round rather than past it.
    @Test func offTheEndIsWhatYouTyped() {
        #expect(CodingBar.cycled(from: 2, by: 1, count: 3) == nil)
        #expect(CodingBar.cycled(from: 0, by: -1, count: 3) == nil)
    }

    @Test func nothingToCycleThrough() {
        #expect(CodingBar.cycled(from: nil, by: 1, count: 0) == nil)
    }
}

/// What Return does with what is in the field.
@MainActor
struct TypedCodeTests {
    private func makeFixture() throws -> (documents: DocumentStore, selection: NSRange) {
        let temp = try TemporaryStore()
        let documents = DocumentStore()
        documents.configure(context: temp.service.context!)
        documents.setSpace(temp.service.activeSpaceID)
        let id = try #require(
            documents.importDocument(name: "P1", text: "Chips and fries and fritters.")
        )
        documents.open(id: id)
        return (documents, NSRange(location: 0, length: 5))
    }

    /// The whole point. Typing a prefix of an existing code and pressing
    /// Return must file the excerpt under what was typed — filing it under the
    /// longer word instead throws away the distinction being drawn.
    @Test func aPrefixOfAnExistingCodeIsItsOwnCode() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        documents.createCode(named: "fries")

        documents.createCode(named: "fri", applyingTo: fixture.selection)

        #expect(documents.codes.contains { $0.text == "fri" })
        #expect(documents.codes.contains { $0.text == "fries" })
        let excerpt = try #require(documents.excerpts.first)
        let code = try #require(documents.code(withID: excerpt.textResourceID))
        #expect(code.text == "fri")
    }

    @Test func capitalsDoNotMakeASecondCode() throws {
        let fixture = try makeFixture()
        let documents = fixture.documents
        let first = try #require(documents.createCode(named: "Fatigue"))

        let second = try #require(documents.createCode(named: "fatigue", applyingTo: fixture.selection))

        #expect(first == second)
        #expect(documents.codes.filter { $0.text.lowercased() == "fatigue" }.count == 1)
    }

    @Test func aCodeIsFoundWhateverItsCapitals() throws {
        let documents = try makeFixture().documents
        documents.createCode(named: "Brick Wall")

        #expect(documents.existingCode(named: "brick wall") != nil)
        #expect(documents.existingCode(named: "BRICK WALL") != nil)
        #expect(documents.existingCode(named: "brick") == nil, "a prefix is not the same code")
    }
}
