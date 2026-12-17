//
//  NoteCardView.swift
//  Conspire
//

import SwiftUI

struct NoteCardView: View {
    @ObservedObject var store: WhiteboardStore
    let entry: NoteDrawEntry
    @FocusState private var isTextEditorFocused: Bool
    @State private var dragGestureActive = false

    private var text: String {
        store.activeNotesByID[entry.noteID]?.text ?? ""
    }

    private var noteBackgroundColor: Color {
        guard let colourIndex = store.activeNotesByID[entry.noteID]?.colour else {
            return WhiteboardStyle.noteBackground
        }
        guard WhiteboardStyle.noteBackgrounds.indices.contains(colourIndex) else {
            return WhiteboardStyle.noteBackground
        }
        return WhiteboardStyle.noteBackgrounds[colourIndex]
    }

    private var noteOutlineColor: Color {
        guard let colourIndex = store.activeNotesByID[entry.noteID]?.colour else {
            return WhiteboardStyle.hoverOutlineColor
        }
        guard WhiteboardStyle.hoverOutlineColors.indices.contains(colourIndex) else {
            return WhiteboardStyle.hoverOutlineColor
        }
        return WhiteboardStyle.hoverOutlineColors[colourIndex]
    }

    private var isEditing: Bool {
        store.editingNoteID == entry.noteID
    }

    private var isBoardStackEntry: Bool {
        !entry.isCarried && !entry.isStampPlacementOverlay
    }

    /// A carried card and the words being typed are not things to pick up.
    private var cursorTarget: CursorTarget {
        (isBoardStackEntry && !isEditing) ? .note : .canvas
    }

    /// Fields this note sits inside. Read from the store's cache rather than
    /// recomputed here — this runs for every note on every render.
    private var containingFields: [FieldChip] {
        guard isBoardStackEntry, entry.isTop else { return [] }
        return store.noteFieldChips[entry.noteID] ?? []
    }

    /// Marks a note whose words are shared with somewhere else, because editing
    /// it will change there too.
    ///
    /// Every note is a library item, so showing this whenever one exists would
    /// put the same badge on every card and say nothing. It appears only when
    /// the item is actually on more than one note.
    @ViewBuilder
    private var libraryChip: some View {
        let resourceID = store.activeNotesByID[entry.noteID]?.textResourceID
        if isBoardStackEntry, entry.isTop, store.noteIsSharedWithAnotherPlace(resourceID) {
            let count = store.textUseCount(resourceID ?? UUID())
            HStack(spacing: 2) {
                Image(systemName: "tray.full.fill")
                Text("\(count)").monospacedDigit()
            }
            .font(.system(size: 7, weight: .semibold))
            .foregroundStyle(.black.opacity(0.45))
            .help("Shared with \(count - 1) other note\(count == 2 ? "" : "s") — editing changes them too")
        }
    }

    @ViewBuilder
    private var fieldChips: some View {
        let fields = containingFields
        if !fields.isEmpty {
            HStack(spacing: 3) {
                ForEach(fields) { field in
                    Text(field.label)
                        .font(.system(size: 8, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(FieldPalette.edge(field.colourIndex).opacity(0.92), in: Capsule())
                        .frame(maxWidth: 62, alignment: .leading)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var stackHovered: Bool {
        store.hoveredGroupID == entry.groupID && isBoardStackEntry
    }

    private var showHoverOutline: Bool {
        stackHovered && entry.isTop
    }

    private var outlineColor: Color {
        if isEditing {
            return noteOutlineColor.mix(with: .black, by: WhiteboardStyle.focusOutlineDarkening)
        }
        return showHoverOutline ? noteOutlineColor : Color.black.opacity(0.12)
    }

    private var outlineWidth: CGFloat {
        if isEditing { return WhiteboardStyle.focusOutlineWidth }
        return showHoverOutline ? WhiteboardStyle.hoverOutlineWidth : 1
    }

    var body: some View {
        ZStack(alignment: .center) {
            RoundedRectangle(cornerRadius: WhiteboardStyle.cornerRadius)
                .fill(noteBackgroundColor)
                .overlay {
                    RoundedRectangle(cornerRadius: WhiteboardStyle.cornerRadius)
                        .stroke(outlineColor, lineWidth: outlineWidth)
                }

            if let stamp = store.activeNotesByID[entry.noteID]?.stamp {
                Image(systemName: stamp)
                    .foregroundStyle(.black.opacity(0.12))
                    .font(.system(size: 80))
            }
            
            Group {
                if isEditing {
                    TextField(
                        "",
                        text: Binding(
                            get: { store.activeNotesByID[entry.noteID]?.text ?? "" },
                            set: { store.updateNoteText(note: entry.noteID, text: $0) }
                        ),
                        axis: .vertical
                    )
                    .font(.body)
                    .foregroundColor(.black)
                    .multilineTextAlignment(.center)
                    .lineLimit(1...WhiteboardStyle.displayMaxLines)
                    .textFieldStyle(.plain)
                    .padding(WhiteboardStyle.textPadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .focused($isTextEditorFocused)
                    .onAppear {
                        // Asserted on the next tick, not during the appear: the
                        // second half of the double-click that started editing
                        // lands after the field exists and takes focus back.
                        Task { @MainActor in isTextEditorFocused = true }
                    }
                } else {
                    Text(text.isEmpty ? " " : text)
                        .font(.body)
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                        .lineLimit(WhiteboardStyle.displayMaxLines)
                        .truncationMode(.tail)
                        .padding(WhiteboardStyle.textPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }

            // Field membership, top-left: the hover affordances live elsewhere on the card.
            VStack {
                HStack {
                    fieldChips
                    Spacer()
                    libraryChip
                }
                Spacer()
            }
            .padding(5)
        }
        .frame(width: WhiteboardStyle.noteSize.width, height: WhiteboardStyle.noteSize.height)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("root"))
                .onChanged { value in
                    guard !entry.isCarried else { return }
                    if !dragGestureActive {
                        if store.beginDrag(
                            groupID: entry.groupID,
                            atRootPoint: value.startLocation,
                            modifiers: InputModifiers.current()
                        ) {
                            dragGestureActive = true
                        }
                    } else {
                        store.updateDrag(atRootPoint: value.location)
                    }
                }
                .onEnded { value in
                    if dragGestureActive {
                        dragGestureActive = false
                        store.endDrag(atRootPoint: value.location)
                    }
                }
        )
        // One tap gesture, not two. A `count: 2` gesture beside a plain one
        // holds the single tap back for the whole double-click interval before
        // it can be sure no second click is coming — which is what made a
        // note's inspector arrive late. The store counts the clicks instead, so
        // the first one acts immediately and the second upgrades it to editing.
        .onTapGesture {
            // Holding notes trumps every creation interaction: the click always means "place".
            if store.isCarrying {
                if isBoardStackEntry {
                    store.handlePrimaryTapOnBoardGroup(groupID: entry.groupID)
                } else {
                    store.stopEditing()
                }
                return
            }
            // String mode (or Command-click as a shortcut into it): start or commit a link from/to this note
            if store.placementMode == .string || InputModifiers.current().command {
                let nodeID: NodeID = .note(entry.noteID)
                if store.linkDraftSource == nil {
                    store.beginLink(from: nodeID)
                } else {
                    store.commitLink(to: nodeID)
                }
                return
            }
            // A click inside the words is the text field's, not the card's.
            guard !isEditing else { return }
            // Adding to a stack is creation, so it belongs to the note tool.
            // In the hand, a click selects — which is what gives the note an
            // inspector like every other object on the canvas — and a second
            // click within the double-click interval opens it for editing.
            if isBoardStackEntry, store.placementMode == .note {
                store.createNoteOnTopOfBoardStack(groupID: entry.groupID)
            } else if isBoardStackEntry {
                switch store.noteClickIntent(for: entry.noteID) {
                case .select:
                    store.selectNote(entry.noteID)
                case .edit:
                    store.startEditing(note: entry.noteID)
                }
            } else {
                store.stopEditing()
            }
        }
        .onChange(of: isEditing) { _, editing in
            if editing {
                Task { @MainActor in isTextEditorFocused = true }
            } else {
                isTextEditorFocused = false
            }
        }
        // The card knows it is being dragged before the store does — the drag
        // gesture sets this on the frame it starts. The store owns every other
        // case, so there is still one decision table.
        .canvasPointer(dragGestureActive ? .grabbing : store.cursor(over: cursorTarget))
    }
}


/// Colour, stamp and delete for the selected note.
///
/// These were three buttons on the card itself — a trash can, a stamp toggle
/// and a pencil — appearing on hover and competing with the note's own text,
/// with the stamp picker hidden behind a right-click on one of them. Notes were
/// the only object on the canvas without a selection, which is why their
/// controls had nowhere else to live. Now they have one, like fields, strings
/// and images.
/// What a code note is holding, under the note.
///
/// The sibling of `NoteInlineInspector` above it, in the same glass, because a
/// note made from a code is two things at once: words you can move around a
/// board, and a claim with evidence underneath it. The inspector above acts on
/// the card; this one acts on what the card stands for.
///
/// It appears only when there is something to show. Every note is a text
/// resource, so a button saying "show quotes" on a note nobody has coded
/// anything to would be on every note on every board, saying nothing.
struct NoteQuotesInspector: View {
    @ObservedObject var documents: DocumentStore
    let resourceID: UUID
    @Binding var isExpanded: Bool

    var body: some View {
        let quotes = documents.quotes(ofCode: resourceID)
        if !quotes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isExpanded ? "Hide quotes" : "Show quotes")
                            .font(.system(size: 11, weight: .medium))
                        Text("\(quotes.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassCapsule()

                if isExpanded {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(quotes) { quote in
                            Button {
                                documents.reveal(quote)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(quote.quotedText)
                                        .font(.system(size: 11))
                                        .italic()
                                        .lineLimit(3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(quote.documentName)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .insetControl(minimumRadius: 7, fill: 0.05)
                            .help("Open \(quote.documentName) at this quote")
                        }
                    }
                    .padding(10)
                    .frame(width: 260)
                    .glassPanel(cornerRadius: WhiteboardStyle.inspectorCornerRadius)
                }
            }
        }
    }
}

struct NoteInlineInspector: View {
    @ObservedObject var store: WhiteboardStore
    let note: NoteRender

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<WhiteboardStyle.noteBackgrounds.count, id: \.self) { index in
                Button {
                    store.setSelectedNoteColour(index)
                } label: {
                    Circle()
                        .fill(WhiteboardStyle.noteBackgrounds[index])
                        .colourDot(isSelected: note.colour == index)
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 14)

            Menu {
                if note.stamp != nil {
                    Button("No stamp") { store.setSelectedNoteStamp(nil) }
                    Divider()
                }
                ForEach(NoteStamp.symbols, id: \.self) { symbol in
                    Button {
                        store.setSelectedNoteStamp(symbol)
                    } label: {
                        Label(NoteStamp.name(for: symbol), systemImage: symbol)
                    }
                }
            } label: {
                // Fixed box: SF Symbols differ in width, so without this the
                // capsule resized every time the stamp changed, and again on
                // hover — which read as the whole inspector jittering.
                Image(systemName: note.stamp ?? "seal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(note.stamp == nil ? .secondary : .primary)
                    .frame(width: 18, height: 16)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Stamp — the faint symbol behind the note's text")

            Divider().frame(height: 14)

            Button(role: .destructive) {
                let id = note.id
                store.selectNote(nil)
                store.deleteNote(id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("Delete note")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassCapsule()
    }
}
