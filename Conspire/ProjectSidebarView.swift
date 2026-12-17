//
//  ProjectSidebarView.swift
//  Conspire
//

import SwiftUI

/// Everything in the space, in one column: the boards, the documents, the
/// codebook and the pictures.
///
/// It replaced a boards chip at one corner and a library panel at another.
/// Two floating panels meant the two halves of a study never appeared
/// together, and nothing said they belonged to the same thing. A study is one
/// set of material looked at in different ways, and the sidebar is where that
/// is said: it does not change when the window switches between a board and a
/// transcript, because what it lists has not changed.
///
/// A real column rather than a floating panel, so the content beside it is
/// never underneath it.
struct ProjectSidebarView: View {
    @ObservedObject var store: WhiteboardStore
    @ObservedObject var persistence: WhiteboardPersistenceService
    @ObservedObject var documents: DocumentStore
    let viewportSize: CGSize
    /// Run after anything that changes which board is open, so the canvas and
    /// its store catch up. The root view owns that wiring.
    let onBoardContextChanged: () -> Void

    @AppStorage("sidebarBoardsOpen") private var boardsOpen = true
    @AppStorage("sidebarDocumentsOpen") private var documentsOpen = true
    @AppStorage("sidebarCodesOpen") private var codesOpen = true
    @AppStorage("sidebarImagesOpen") private var imagesOpen = false

    @State private var renameBoardID: UUID?
    @State private var boardRenameDraft = ""
    @State private var pendingDeleteBoard: BoardSummary?
    @State private var renameDocumentID: UUID?
    @State private var documentRenameDraft = ""
    @State private var pendingDeleteDocument: DocumentSummary?
    @State private var pendingDeleteCode: CodeEntry?
    @State private var renamingCodeID: UUID?
    @State private var renameText = ""
    @State private var isRenamingSpace = false
    @State private var spaceRenameDraft = ""
    @State private var isConfirmingSpaceDelete = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpaceMenu(
                persistence: persistence,
                isRenaming: $isRenamingSpace,
                renameDraft: $spaceRenameDraft,
                isConfirmingDelete: $isConfirmingSpaceDelete,
                onChanged: {
                    commitPendingRenames()
                    onBoardContextChanged()
                }
            )
            .padding(.horizontal, WhiteboardStyle.panelPadding)
            .padding(.top, WhiteboardStyle.windowControlsClearance)
            .padding(.bottom, 8)

            searchField
                .padding(.horizontal, WhiteboardStyle.panelPadding)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    boardsSection
                    documentsSection
                    codesSection
                    imagesSection
                }
                .padding(.horizontal, WhiteboardStyle.panelPadding)
                .padding(.bottom, WhiteboardStyle.panelPadding)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .confirmationDialog(
            "Delete \"\(pendingDeleteBoard?.name ?? "")\"?",
            isPresented: binding(for: $pendingDeleteBoard),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let board = pendingDeleteBoard {
                    persistence.deleteBoard(id: board.id)
                    onBoardContextChanged()
                }
                pendingDeleteBoard = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteBoard = nil }
        } message: {
            Text("This will remove the board and all its notes. This action cannot be undone.")
        }
        .confirmationDialog(
            "Delete \"\(pendingDeleteDocument?.name ?? "")\"?",
            isPresented: binding(for: $pendingDeleteDocument),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let document = pendingDeleteDocument { documents.delete(id: document.id) }
                pendingDeleteDocument = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteDocument = nil }
        } message: {
            Text(
                "This will remove the document and everything coded in it. "
                + "This action cannot be undone."
            )
        }
        .confirmationDialog(
            "Delete \"\(pendingDeleteCode?.text ?? "")\"?",
            isPresented: binding(for: $pendingDeleteCode),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let code = pendingDeleteCode {
                    store.deleteTextResource(code.id)
                    if documents.highlightedCodeID == code.id { documents.highlightedCodeID = nil }
                    documents.reloadCoding()
                }
                pendingDeleteCode = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteCode = nil }
        } message: {
            let count = pendingDeleteCode?.excerptCount ?? 0
            let below = documents.codes.filter { $0.parentID == pendingDeleteCode?.id }.count
            let orphans = below == 0
                ? ""
                : " The \(below) code\(below == 1 ? "" : "s") under it move\(below == 1 ? "s" : "") "
                    + "back to the top rather than going with it."
            Text(
                count == 0
                    ? "Notes made from it keep their words.\(orphans) This action cannot be undone."
                    : "This also removes the \(count) excerpt\(count == 1 ? "" : "s") marked with "
                        + "it. Notes made from it keep their words.\(orphans) "
                        + "This action cannot be undone."
            )
        }
    }

    // MARK: - Sections

    private var boardsSection: some View {
        Section(
            title: "Boards",
            count: persistence.boards.count,
            isOpen: $boardsOpen,
            action: ("plus", "New board in this space", {
                commitPendingRenames()
                persistence.createBoard()
                documents.closeDocument()
                onBoardContextChanged()
            })
        ) {
            ForEach(filteredBoards) { board in
                BoardRowView(
                    board: board,
                    isActive: store.activeBoardID == board.id && documents.openDocumentID == nil,
                    isRenaming: renameBoardID == board.id,
                    renameDraft: $boardRenameDraft,
                    canDelete: persistence.boardCount() > 1,
                    onSelect: {
                        commitPendingRenames()
                        documents.closeDocument()
                        persistence.selectBoard(id: board.id)
                        onBoardContextChanged()
                    },
                    onBeginRename: {
                        commitPendingRenames()
                        boardRenameDraft = board.name
                        renameBoardID = board.id
                    },
                    onCommitRename: {
                        persistence.renameBoard(id: board.id, name: boardRenameDraft)
                        renameBoardID = nil
                        onBoardContextChanged()
                    },
                    onRequestDelete: { pendingDeleteBoard = board }
                )
            }
        }
    }

    private var documentsSection: some View {
        Section(
            title: "Documents",
            count: documents.documents.count,
            isOpen: $documentsOpen,
            action: ("plus", "Import a transcript", importDocuments)
        ) {
            if documents.documents.isEmpty {
                emptyNote("Import a transcript to code it.")
            } else {
                ForEach(filteredDocuments) { document in
                    DocumentRowView(
                        document: document,
                        isActive: documents.openDocumentID == document.id,
                        isRenaming: renameDocumentID == document.id,
                        renameDraft: $documentRenameDraft,
                        onSelect: { documents.open(id: document.id) },
                        onBeginRename: {
                            commitPendingRenames()
                            documentRenameDraft = document.name
                            renameDocumentID = document.id
                        },
                        onCommitRename: {
                            documents.rename(id: document.id, name: documentRenameDraft)
                            renameDocumentID = nil
                        },
                        onRequestDelete: { pendingDeleteDocument = document }
                    )
                }
            }
        }
    }

    /// The codebook, and under a chosen code, the data behind it.
    private var codesSection: some View {
        Section(title: "Codes", count: documents.codes.count, isOpen: $codesOpen) {
            if documents.codes.isEmpty {
                emptyNote("Select text in a document and name it.")
            } else {
                ForEach(searching ? searchResults : documents.codeTree) { node in
                    CodeNodeRow(
                        store: store,
                        documents: documents,
                        node: node,
                        depth: 0,
                        renamingCodeID: $renamingCodeID,
                        renameText: $renameText,
                        pendingDeleteCode: $pendingDeleteCode
                    )
                }
            }
        }
        // Dropped on the section rather than on a code: out of whatever it was
        // under and back to the top.
        .dropDestination(for: LibraryDragPayload.self) { items, _ in
            guard let payload = items.first, payload.kind == .text else { return false }
            return store.setTextResourceParent(payload.resourceID, to: nil)
        }
    }

    private var imagesSection: some View {
        Section(
            title: "Images",
            count: store.imageResources.count,
            isOpen: $imagesOpen,
            action: ("photo.badge.plus", "Add an image", {
                store.presentImageImporter(
                    atWorld: store.viewportCenterWorld(viewportSize: viewportSize)
                )
            })
        ) {
            if store.imageResources.isEmpty {
                emptyNote("Drop a picture on a board and it appears here.")
            } else {
                ForEach(filteredImages) { resource in
                    LibraryThumbnail(image: store.imageThumbnails[resource.id])
                        .draggable(LibraryDragPayload(kind: .image, resourceID: resource.id)) {
                            LibraryThumbnail(image: store.imageThumbnails[resource.id])
                                .frame(width: 120)
                        }
                        .help(resource.name)
                        .contextMenu {
                            Button(role: .destructive) {
                                store.deleteImageResource(resource.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            }
        }
    }

    // MARK: - Pieces

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("Search", text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .insetControl(minimumRadius: 7, fill: 0.07)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }

    private func binding<T>(for state: Binding<T?>) -> Binding<Bool> {
        Binding(get: { state.wrappedValue != nil }, set: { if !$0 { state.wrappedValue = nil } })
    }

    // MARK: - Filtering

    private var term: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredBoards: [BoardSummary] {
        term.isEmpty ? persistence.boards
            : persistence.boards.filter { $0.name.lowercased().contains(term) }
    }

    private var filteredDocuments: [DocumentSummary] {
        term.isEmpty ? documents.documents
            : documents.documents.filter { $0.name.lowercased().contains(term) }
    }

    private var searching: Bool { !term.isEmpty }

    /// While searching, the tree is flattened: a hit three levels down is a
    /// hit, and hiding it behind its parents would be the opposite of
    /// searching for it.
    private var searchResults: [CodeNode] {
        filteredCodes.map {
            CodeNode(code: $0, children: [], totalExcerptCount: $0.excerptCount)
        }
    }

    private var filteredCodes: [CodeEntry] {
        term.isEmpty ? documents.codes
            : documents.codes.filter { $0.text.lowercased().contains(term) }
    }

    private var filteredImages: [ImageResource] {
        term.isEmpty ? store.imageResources
            : store.imageResources.filter { $0.name.lowercased().contains(term) }
    }

    // MARK: - Doing things

    private func importDocuments() {
        let urls = DocumentImportPanel.run()
        guard !urls.isEmpty else { return }
        if let first = documents.importDocuments(at: urls).first {
            documents.open(id: first)
        }
    }

    /// A rename in progress is committed by moving away from it, the same as
    /// clicking elsewhere.
    private func commitPendingRenames() {
        if let id = renameBoardID {
            persistence.renameBoard(id: id, name: boardRenameDraft)
            renameBoardID = nil
        }
        if let id = renameDocumentID {
            documents.rename(id: id, name: documentRenameDraft)
            renameDocumentID = nil
        }
    }
}

// MARK: - A section

/// A heading, a count, an optional button, and rows.
///
/// Its own type because there are four of them and they differed only in what
/// they listed — and because a collapsed section has to stay collapsed between
/// launches, which is a stored value per section rather than per sidebar.
private struct Section<Content: View>: View {
    let title: String
    let count: Int
    @Binding var isOpen: Bool
    var action: (symbol: String, help: String, run: () -> Void)?
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        count: Int,
        isOpen: Binding<Bool>,
        action: (symbol: String, help: String, run: () -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.count = count
        self._isOpen = isOpen
        self.action = action
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(WhiteboardStyle.panelAnimation) { isOpen.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .foregroundStyle(.secondary)
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("\(count)")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if let action {
                    Button(action: action.run) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(action.help)
                }
            }

            if isOpen {
                VStack(alignment: .leading, spacing: 4) {
                    content()
                }
            }
        }
    }
}

// MARK: - Rows

private struct BoardRowView: View {
    let board: BoardSummary
    let isActive: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let canDelete: Bool
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onRequestDelete: () -> Void

    @FocusState private var renameFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.on.square")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            if isRenaming {
                TextField("Name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .focused($renameFocused)
                    .onSubmit(onCommitRename)
                    .onAppear { renameFocused = true }
                    .onChange(of: renameFocused) { _, focused in
                        if !focused && isRenaming { onCommitRename() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(board.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("\(board.noteCount)")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .rowChrome(isActive: isActive)
        .onTapGesture { if !isRenaming { onSelect() } }
        .contextMenu {
            Button { onBeginRename() } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) {
                onRequestDelete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(!canDelete)
        }
    }
}

private struct DocumentRowView: View {
    let document: DocumentSummary
    let isActive: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: () -> Void
    let onRequestDelete: () -> Void

    @FocusState private var renameFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            if isRenaming {
                TextField("Name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .focused($renameFocused)
                    .onSubmit(onCommitRename)
                    .onAppear { renameFocused = true }
                    .onChange(of: renameFocused) { _, focused in
                        if !focused && isRenaming { onCommitRename() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(document.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .rowChrome(isActive: isActive)
        .onTapGesture { if !isRenaming { onSelect() } }
        .contextMenu {
            Button { onBeginRename() } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) {
                onRequestDelete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// A code, whatever sits under it, and when it is the one chosen, the quotes
/// behind it.
///
/// The quotes are the point. A code is a claim about the data, and the only
/// way to know whether it still holds is to read what is under it — which is
/// also how you find the one that has quietly become two.
///
/// Recursive, because a codebook is. Dragging one code onto another is how a
/// theme gets made: in inductive work you do not know the themes until late,
/// so the shape has to be something you rearrange rather than declare.
private struct CodeNodeRow: View {
    @ObservedObject var store: WhiteboardStore
    @ObservedObject var documents: DocumentStore
    let node: CodeNode
    let depth: Int
    @Binding var renamingCodeID: UUID?
    @Binding var renameText: String
    @Binding var pendingDeleteCode: CodeEntry?

    @State private var isOpen = true
    @State private var isTarget = false
    @FocusState private var renameFocused: Bool

    private var code: CodeEntry { node.code }
    private var isSelected: Bool { documents.highlightedCodeID == code.id }
    private var isRenaming: Bool { renamingCodeID == code.id }
    private var quotes: [QuoteUse] { isSelected ? documents.quotes(ofCode: code.id) : [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row
            if isSelected { quoteList }
            if isOpen {
                ForEach(node.children) { child in
                    CodeNodeRow(
                        store: store,
                        documents: documents,
                        node: child,
                        depth: depth + 1,
                        renamingCodeID: $renamingCodeID,
                        renameText: $renameText,
                        pendingDeleteCode: $pendingDeleteCode
                    )
                }
            }
        }
    }

    // MARK: - The row

    private var row: some View {
        HStack(spacing: 7) {
            disclosure
            colourDot
            name
            counts
        }
        .rowChrome(isActive: isSelected)
        .overlay(alignment: .leading) {
            // Where a dropped code would land.
            if isTarget {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .padding(.leading, CGFloat(depth) * 13)
        .onTapGesture { if !isRenaming { toggleSelection() } }
        // A code is a text resource, so it drags onto a board exactly as it
        // did when the library held it — and onto another code to nest.
        .draggable(LibraryDragPayload(kind: .text, resourceID: code.id)) {
            Text(code.text).lineLimit(1).padding(6)
        }
        .dropDestination(for: LibraryDragPayload.self) { items, _ in
            guard let payload = items.first, payload.kind == .text else { return false }
            return store.setTextResourceParent(payload.resourceID, to: code.id)
        } isTargeted: { isTarget = $0 }
        .contextMenu {
            Button { beginRename() } label: { Label("Rename", systemImage: "pencil") }
            if code.parentID != nil {
                Button {
                    store.setTextResourceParent(code.id, to: nil)
                } label: {
                    Label("Move to the top", systemImage: "arrow.up.to.line")
                }
            }
            Divider()
            Button(role: .destructive) {
                pendingDeleteCode = code
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var disclosure: some View {
        if node.children.isEmpty {
            // Keeps every name on the same line whether or not it has children.
            Color.clear.frame(width: 9, height: 9)
        } else {
            Button {
                withAnimation(.easeOut(duration: 0.12)) { isOpen.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 9, height: 9)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// The dot is the colour control: a code's colour is the one thing about it
    /// you are forever adjusting, because the gutter is read at a glance and
    /// two neighbours in the same hue are unreadable.
    private var colourDot: some View {
        Menu {
            ForEach(WhiteboardStyle.codeColours.indices, id: \.self) { index in
                Button {
                    store.setTextResourceColour(code.id, index)
                } label: {
                    Label {
                        Text("Colour \(index + 1)")
                    } icon: {
                        Image(systemName: code.colourIndex == index
                            ? "largecircle.fill.circle" : "circle.fill")
                    }
                }
            }
        } label: {
            Circle()
                .fill(WhiteboardStyle.codeColour(code.colourIndex))
                .frame(width: 7, height: 7)
                .contentShape(Rectangle().inset(by: -4))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Colour")
    }

    @ViewBuilder
    private var name: some View {
        if isRenaming {
            TextField("", text: $renameText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($renameFocused)
                .onSubmit { commitRename() }
                .onExitCommand { renamingCodeID = nil }
                .onAppear { renameFocused = true }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(code.text)
                .font(.system(size: 13))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var counts: some View {
        // With children, the rolled-up number: a theme's own count is usually
        // nothing, because the quotes sit on the codes underneath it.
        let shown = node.children.isEmpty ? code.excerptCount : node.totalExcerptCount
        if shown > 0 {
            Text("\(shown)")
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help(node.children.isEmpty
                    ? "\(shown) excerpt\(shown == 1 ? "" : "s")"
                    : "\(shown) excerpt\(shown == 1 ? "" : "s") here and below")
        }
        let uses = store.textUseCount(code.id)
        if uses > 0 {
            Image(systemName: "square.on.square")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .help("On \(uses) place\(uses == 1 ? "" : "s") on the boards")
        }
    }

    @ViewBuilder
    private var quoteList: some View {
        if quotes.isEmpty {
            Text("Not yet in any document")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.leading, CGFloat(depth) * 13 + 14)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(quotes) { quote in
                    Button {
                        documents.reveal(quote)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(quote.quotedText)
                                .font(.system(size: 11.5))
                                .italic()
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(quote.documentName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .insetControl(minimumRadius: 6, fill: 0.04)
                    .help("Show this in \(quote.documentName)")
                }
            }
            .padding(.leading, CGFloat(depth) * 13 + 14)
        }
    }

    // MARK: - Doing things to it

    private func toggleSelection() {
        documents.highlightedCodeID = isSelected ? nil : code.id
    }

    private func beginRename() {
        renameText = code.text
        renamingCodeID = code.id
    }

    /// Renaming a code renames the words themselves, so every note carrying
    /// them on every board says the new thing too. That is the point of a code
    /// being a shared resource rather than a label — in iterative analysis a
    /// code gets renamed constantly, and a board full of the old name is how
    /// an analysis quietly goes out of date.
    private func commitRename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingCodeID = nil
        guard !trimmed.isEmpty, trimmed != code.text else { return }
        store.updateTextResource(code.id, text: trimmed)
    }
}

private extension View {
    /// The one row background, so a board, a document and a code are plainly
    /// the same kind of thing in the same list.
    func rowChrome(isActive: Bool) -> some View {
        self
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isActive ? Color.primary.opacity(0.12) : Color.clear)
            )
    }
}

// MARK: - The space switcher

private struct SpaceMenu: View {
    @ObservedObject var persistence: WhiteboardPersistenceService
    @Binding var isRenaming: Bool
    @Binding var renameDraft: String
    @Binding var isConfirmingDelete: Bool
    let onChanged: () -> Void

    var body: some View {
        Menu {
            ForEach(persistence.spaces) { space in
                Button {
                    persistence.selectSpace(id: space.id)
                    onChanged()
                } label: {
                    if space.id == persistence.activeSpaceID {
                        Label(space.name, systemImage: "checkmark")
                    } else {
                        Text(space.name)
                    }
                }
            }
            Divider()
            Button("New Space") {
                persistence.createSpace()
                onChanged()
            }
            Button("Rename Space…") {
                renameDraft = persistence.activeSpaceName
                isRenaming = true
            }
            if persistence.spaceCount() > 1 {
                Button("Delete Space…", role: .destructive) { isConfirmingDelete = true }
            }
        } label: {
            HStack(spacing: 4) {
                Text(persistence.activeSpaceName.isEmpty ? "Space" : persistence.activeSpaceName)
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .alert("Rename space", isPresented: $isRenaming) {
            TextField("Name", text: $renameDraft)
            Button("Rename") {
                if let id = persistence.activeSpaceID {
                    persistence.renameSpace(id: id, name: renameDraft)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("")
        }
        .confirmationDialog(
            "Delete \"\(persistence.activeSpaceName)\"?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id = persistence.activeSpaceID {
                    persistence.deleteSpace(id: id)
                    onChanged()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = persistence.spaces
                .first { $0.id == persistence.activeSpaceID }?.boardCount ?? 0
            Text(
                "This removes the space and its \(count) board\(count == 1 ? "" : "s"), "
                + "with everything on them, and its documents. This cannot be undone."
            )
        }
    }
}
