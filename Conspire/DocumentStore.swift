//
//  DocumentStore.swift
//  Conspire
//

import Combine
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The documents in a space, and whichever one is open.
///
/// Its own object rather than more of `WhiteboardPersistenceService`: a
/// document has nothing to do with a board, and the reading surface needs none
/// of what that service spends its time on — pan, scale, groups, the note
/// render pass that runs on every keystroke. The two meet only at the space.
@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var documents: [DocumentSummary] = []
    /// nil means the board is what the window is showing.
    @Published private(set) var openDocumentID: UUID?
    @Published private(set) var openDocumentName: String = ""
    /// The open document's words, held once. Immutable, so nothing has to
    /// watch it for changes.
    @Published private(set) var openDocumentText: String = ""

    /// The open document's excerpts. Everything the reader draws comes from
    /// here, so there is one list and not a view's private copy of it.
    @Published private(set) var excerpts: [Excerpt] = []
    /// The space's text resources, seen as codes. Rebuilt whenever an excerpt
    /// is made or removed, because the counts are part of what a codebook is.
    @Published private(set) var codes: [CodeEntry] = []
    /// The same codes, nested. The flat list stays because that is what
    /// suggesting and counting want; the sidebar wants the shape.
    @Published private(set) var codeTree: [CodeNode] = []
    /// What is selected in the reader, in UTF-16 offsets. The coding bar is
    /// whatever this is.
    @Published var selection: NSRange?
    /// Where the reader was last clicked with nothing selected. A click on a
    /// highlight is how you ask what is on it, so this is a question rather
    /// than an edit — which is also the shape a keyboard cursor will need.
    @Published var caret: Int?
    /// The code whose excerpts the reader should pick out, chosen in the
    /// sidebar. nil means treat them all alike.
    @Published var highlightedCodeID: UUID?
    /// A place in the text to scroll to and show. Carries a token so asking
    /// twice for the same words still moves the view the second time.
    @Published private(set) var reveal: Reveal?

    struct Reveal: Equatable {
        let range: NSRange
        let token: Int
    }

    /// True when the live selection was made with the keys. The coding bar
    /// uses it to know whether taking focus would be helpful or would snatch
    /// the keys out of the middle of a motion.
    @Published var selectionFromKeyboard = false
    /// Return in the reader asks for the code field; Escape in the field asks
    /// for the reader back. Tokens, so asking twice works twice.
    @Published private(set) var codingFocusToken = 0
    @Published private(set) var readerFocusToken = 0

    /// A motion asked for from outside the text view — a button in the
    /// header. Tokened like the others so the same one twice runs twice.
    @Published private(set) var command: CommandRequest?

    struct CommandRequest: Equatable {
        let command: ReaderCommand
        let token: Int
    }

    private var revealToken = 0
    private var commandToken = 0

    func send(_ command: ReaderCommand) {
        commandToken += 1
        self.command = CommandRequest(command: command, token: commandToken)
    }

    func requestCodingFocus() { codingFocusToken += 1 }

    /// Hands the keys back to the text, leaving the selection and the cursor
    /// exactly as they were.
    func focusReader() { readerFocusToken += 1 }

    var context: ModelContext?
    private var spaceID: UUID?
    /// Fired when excerpts change, so the library's counts can follow. Same
    /// shape as `onLibraryChanged` on the persistence service, for the same
    /// reason: the other side owns its own lists.
    var onExcerptsChanged: (() -> Void)?

    /// What an import will accept. Plain text only for now — anything with a
    /// layout to lose is a different job.
    static let importableTypes: [UTType] = [.plainText, .utf8PlainText, .text]

    func configure(context: ModelContext) {
        self.context = context
    }

    /// Follows the space the rest of the app is in. Closing the open document
    /// on the way out is the point: a document belongs to one space, and
    /// leaving it on screen after switching would be showing somebody another
    /// study's transcript.
    func setSpace(_ id: UUID?) {
        guard id != spaceID else { return }
        spaceID = id
        closeDocument()
        refresh()
    }

    func refresh() {
        loadCodes()
        guard let context, let spaceID else {
            documents = []
            return
        }
        let target = spaceID
        let list = (try? context.fetch(FetchDescriptor<DocumentEntity>(
            predicate: #Predicate { $0.spaceID == target },
            sortBy: [SortDescriptor(\.importedAt, order: .reverse)]
        ))) ?? []
        documents = list.map { $0.toSummary() }
    }

    // MARK: - Importing

    /// Reads each file and keeps the ones that are text. Returns what came in,
    /// so the caller can open a single import and say nothing about a batch.
    @discardableResult
    func importDocuments(at urls: [URL]) -> [UUID] {
        urls.compactMap { url in
            guard let text = Self.readText(at: url) else { return nil }
            return importDocument(
                name: url.deletingPathExtension().lastPathComponent, text: text
            )
        }
    }

    @discardableResult
    func importDocument(name: String, text: String) -> UUID? {
        guard let context, let spaceID else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = DocumentEntity(
            spaceID: spaceID,
            name: trimmed.isEmpty ? "Untitled" : String(trimmed.prefix(80)),
            text: DocumentText.normalised(text)
        )
        context.insert(document)
        try? context.save()
        refresh()
        return document.id
    }

    /// UTF-8 first, because that is what a transcript export is, and the
    /// system's guess second. A file neither can read is not text and is left
    /// alone rather than imported as mojibake.
    static func readText(at url: URL) -> String? {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else { return nil }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        var used: String.Encoding = .utf8
        return try? String(contentsOf: url, usedEncoding: &used)
    }

    // MARK: - Opening

    func open(id: UUID) {
        guard let document = documentEntity(id: id) else { return }
        openDocumentID = document.id
        openDocumentName = document.name
        openDocumentText = document.text
        selection = nil
        caret = nil
        reloadCoding()
    }

    func closeDocument() {
        openDocumentID = nil
        openDocumentName = ""
        openDocumentText = ""
        selection = nil
        caret = nil
        reveal = nil
        excerpts = []
        // The codebook stays. A code belongs to the space, not to whichever
        // transcript happens to be open — on a board it is the whole point of
        // the sidebar, and clearing it here is what made a board report none.
    }

    // MARK: - Finding a quote again

    /// Every excerpt carrying a code, across the space, with the document each
    /// came from.
    ///
    /// The codebook's other half: a code is only worth the data behind it, and
    /// "show me what I called this" is the question that makes a code either
    /// hold together or fall apart into two.
    func quotes(ofCode codeID: UUID) -> [QuoteUse] {
        guard let context, let spaceID else { return [] }
        let target = codeID
        let rows = (try? context.fetch(FetchDescriptor<ExcerptEntity>(
            predicate: #Predicate { $0.textResourceID == target }
        ))) ?? []
        guard !rows.isEmpty else { return [] }

        let space = spaceID
        let names = Dictionary(
            ((try? context.fetch(FetchDescriptor<DocumentEntity>(
                predicate: #Predicate { $0.spaceID == space }
            ))) ?? []).map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )

        return rows
            .compactMap { row -> QuoteUse? in
                // An excerpt whose document is in another space is not this
                // space's business, and nothing here should show it.
                guard let name = names[row.documentID] else { return nil }
                return QuoteUse(
                    id: row.id,
                    documentID: row.documentID,
                    documentName: name,
                    quotedText: row.quotedText,
                    start: row.start,
                    length: row.length,
                    isInOpenDocument: row.documentID == openDocumentID
                )
            }
            .sorted {
                if $0.documentName != $1.documentName {
                    return $0.documentName.localizedCaseInsensitiveCompare($1.documentName)
                        == .orderedAscending
                }
                return $0.start < $1.start
            }
    }

    /// Opens the document if it is not already open, then asks the reader to
    /// scroll to the words and show them.
    func reveal(_ quote: QuoteUse) {
        if openDocumentID != quote.documentID {
            open(id: quote.documentID)
        }
        revealToken += 1
        reveal = Reveal(
            range: NSRange(location: quote.start, length: quote.length), token: revealToken
        )
    }

    /// The excerpts sitting under a point in the text — what a click on a
    /// highlight is asking about.
    func excerptsAt(_ offset: Int) -> [Excerpt] {
        excerpts.filter { $0.start <= offset && offset < $0.start + $0.length }
    }

    // MARK: - Coding

    /// The excerpts of the open document and the codebook around them.
    ///
    /// Both at once, always: an excerpt changes a code's count, and a codebook
    /// showing a count that is one behind is worse than one showing none.
    func reloadCoding() {
        loadExcerpts()
        loadCodes()
        onExcerptsChanged?()
    }

    private func loadExcerpts() {
        guard let context, let documentID = openDocumentID else {
            excerpts = []
            return
        }
        let target = documentID
        let rows = (try? context.fetch(FetchDescriptor<ExcerptEntity>(
            predicate: #Predicate { $0.documentID == target }
        ))) ?? []
        excerpts = rows.map { $0.toExcerpt() }.sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.createdAt < $1.createdAt
        }
    }

    /// Every text resource in the space, with how many excerpts carry it.
    ///
    /// Counted across the space rather than the open document: "how much of
    /// the study says this" is the question a codebook answers, and it does
    /// not change depending on which transcript happens to be on screen.
    func loadCodes() {
        guard let context, let spaceID else {
            codes = []
            codeTree = []
            return
        }
        let target = spaceID
        let resources = (try? context.fetch(FetchDescriptor<TextResourceEntity>(
            predicate: #Predicate { $0.spaceID == target }
        ))) ?? []

        var counts: [UUID: Int] = [:]
        for excerpt in (try? context.fetch(FetchDescriptor<ExcerptEntity>())) ?? [] {
            counts[excerpt.textResourceID, default: 0] += 1
        }

        codes = resources
            .map { resource in
                let value = resource.toResource()
                return CodeEntry(
                    id: value.id,
                    text: value.text,
                    colourIndex: CodeColour.index(for: value),
                    excerptCount: counts[value.id] ?? 0,
                    parentID: value.parentID
                )
            }
            .sorted {
                if $0.excerptCount != $1.excerptCount { return $0.excerptCount > $1.excerptCount }
                return $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending
            }
        codeTree = CodeHierarchy.tree(of: codes)
    }

    /// Codes matching what has been typed, most useful first.
    ///
    /// An exact match leads, then anything starting with the term, then
    /// anything containing it — so a code you have used before is one Return
    /// away and never behind a longer name that merely contains it.
    func suggestions(matching term: String) -> [CodeEntry] {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return codes }
        return codes
            .compactMap { code -> (CodeEntry, Int)? in
                let haystack = code.text.lowercased()
                if haystack == needle { return (code, 0) }
                if haystack.hasPrefix(needle) { return (code, 1) }
                if haystack.contains(needle) { return (code, 2) }
                return nil
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 < $1.1 }
                return $0.0.excerptCount > $1.0.excerptCount
            }
            .map(\.0)
    }

    func code(withID id: UUID) -> CodeEntry? {
        codes.first { $0.id == id }
    }

    /// True when a code of exactly these words already exists, so the bar can
    /// offer to apply it rather than to make a second one saying the same.
    func existingCode(named name: String) -> CodeEntry? {
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        return codes.first { $0.text.lowercased() == needle }
    }

    /// The excerpts covering a selection, which is what the bar shows as
    /// already applied.
    func excerptsCovering(_ range: NSRange) -> [Excerpt] {
        excerpts.filter {
            $0.start <= range.location && $0.start + $0.length >= NSMaxRange(range)
        }
    }

    /// Marks a span with a code. Returns the excerpt, new or already there.
    ///
    /// Applying the same code to the same span twice is a slip, not an
    /// instruction to record it twice, so it hands back what is already there.
    /// Two *different* codes on one span are two excerpts, which is the point.
    @discardableResult
    func apply(codeID: UUID, to range: NSRange) -> UUID? {
        guard let context, let documentID = openDocumentID else { return nil }
        guard let tight = DocumentText.tightened(range, in: openDocumentText) else { return nil }

        if let existing = excerpts.first(where: {
            $0.textResourceID == codeID && $0.start == tight.location && $0.length == tight.length
        }) {
            return existing.id
        }

        let excerpt = ExcerptEntity(
            documentID: documentID,
            textResourceID: codeID,
            start: tight.location,
            length: tight.length,
            quotedText: (openDocumentText as NSString).substring(with: tight)
        )
        context.insert(excerpt)
        try? context.save()
        reloadCoding()
        return excerpt.id
    }

    /// Makes a code and marks the span with it in one move, which is what
    /// coding inductively is: the code does not exist until the data asks for
    /// it. Hands back an existing code of the same words rather than a second
    /// one saying the same thing.
    @discardableResult
    func createCode(named name: String, applyingTo range: NSRange? = nil) -> UUID? {
        guard let context, let spaceID else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let codeID: UUID
        if let existing = existingCode(named: trimmed) {
            codeID = existing.id
        } else {
            let resource = TextResourceEntity(
                spaceID: spaceID,
                text: String(trimmed.prefix(200)),
                colour: nextColourIndex()
            )
            context.insert(resource)
            try? context.save()
            codeID = resource.id
            reloadCoding()
        }

        if let range { apply(codeID: codeID, to: range) }
        return codeID
    }

    /// The next colour in the palette, by how many resources have been given
    /// one. A resource that never asked for a colour — a sticky note's words —
    /// has not taken a place in the rotation, so the first few codes somebody
    /// makes are still the first few colours.
    private func nextColourIndex() -> Int {
        guard let context, let spaceID else { return 0 }
        let target = spaceID
        let resources = (try? context.fetch(FetchDescriptor<TextResourceEntity>(
            predicate: #Predicate { $0.spaceID == target }
        ))) ?? []
        return resources.filter { $0.colour != nil }.count % WhiteboardStyle.codeColours.count
    }

    func removeExcerpt(_ id: UUID) {
        guard let context else { return }
        let target = id
        guard let entity = try? context.fetch(
            FetchDescriptor<ExcerptEntity>(predicate: #Predicate { $0.id == target })
        ).first else { return }
        context.delete(entity)
        try? context.save()
        reloadCoding()
    }

    // MARK: - Editing the document, not its text

    func rename(id: UUID, name: String) {
        guard let document = documentEntity(id: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        document.name = String(trimmed.prefix(80))
        document.updatedAt = .now
        try? context?.save()
        if openDocumentID == id { openDocumentName = document.name }
        refresh()
    }

    /// Takes the excerpts with it.
    ///
    /// They are scoped by a plain `documentID` rather than a relationship, so
    /// nothing cascades — the same hazard `purgeBoardScopedEntities` exists
    /// for, and the same answer.
    func delete(id: UUID) {
        guard let context, let document = documentEntity(id: id) else { return }
        for excerpt in excerpts(ofDocument: id) { context.delete(excerpt) }
        context.delete(document)
        try? context.save()
        if openDocumentID == id { closeDocument() }
        refresh()
    }

    func documentEntity(id: UUID) -> DocumentEntity? {
        guard let context else { return nil }
        let target = id
        return try? context.fetch(
            FetchDescriptor<DocumentEntity>(predicate: #Predicate { $0.id == target })
        ).first
    }

    func excerpts(ofDocument id: UUID) -> [ExcerptEntity] {
        guard let context else { return [] }
        let target = id
        return (try? context.fetch(
            FetchDescriptor<ExcerptEntity>(predicate: #Predicate { $0.documentID == target })
        )) ?? []
    }
}

// MARK: - The text itself

enum DocumentText {
    /// Settles line endings and drops a byte-order mark, once, on the way in.
    ///
    /// Only safe to do here, and necessary here: every excerpt is a pair of
    /// offsets into this text, so the moment one exists the text can never be
    /// touched again. A CRLF left in place would count two UTF-16 units per
    /// line break for the rest of the document's life, and a transcript
    /// exported from Windows would quietly disagree with one exported from
    /// anywhere else.
    /// A selection, trimmed to the words inside it.
    ///
    /// A drag almost always takes a space or a newline with it, and a
    /// double-click on the last word of a line takes the line break. Those
    /// make for excerpts whose quoted text starts with a blank, and for two
    /// excerpts over what a reader would call the same words failing to line
    /// up. Returns nil when there is nothing but whitespace in there.
    static func tightened(_ range: NSRange, in text: String) -> NSRange? {
        let string = text as NSString
        guard range.location >= 0, range.length > 0,
              NSMaxRange(range) <= string.length
        else { return nil }

        var start = range.location
        var end = NSMaxRange(range)
        let whitespace = CharacterSet.whitespacesAndNewlines

        while start < end,
              let scalar = Unicode.Scalar(string.character(at: start)),
              whitespace.contains(scalar) {
            start += 1
        }
        while end > start,
              let scalar = Unicode.Scalar(string.character(at: end - 1)),
              whitespace.contains(scalar) {
            end -= 1
        }
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    static func normalised(_ text: String) -> String {
        var out = text
        if out.hasPrefix("\u{FEFF}") { out.removeFirst() }
        return out
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}
