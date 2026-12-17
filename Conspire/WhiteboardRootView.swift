//
//  WhiteboardRootView.swift
//  Conspire
//

import SwiftUI
import SwiftData

struct WhiteboardRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.undoManager) private var undoManager
    @StateObject private var store = WhiteboardStore()
    @StateObject private var persistence = WhiteboardPersistenceService()
    @StateObject private var documents = DocumentStore()
    @AppStorage("isSidebarCollapsed") private var isSidebarCollapsed: Bool = true
    @AppStorage("showDebugHUD") private var showDebugHUD: Bool = false
    @State private var didBootstrap = false
    /// The canvas's own size, which is the window minus the sidebar.
    @State private var canvasSize: CGSize = .zero
    /// Whether the selected code note is showing what is under it. Closed again
    /// whenever the selection moves, because it belongs to that note.
    @State private var showingNoteQuotes = false
    
    @State private var shiftHeld = false
    @State private var commandHeld = false
    @State private var optionHeld = false
    
    @Namespace private var keyboardHints
    
    private var hintPrimaryLabel: String {
        store.carriedGroup != nil ? "Place note" : "Create note"
    }

    private var hintSecondaryLabel: String {
        "Right-click to pick up · drag to move"
    }

    private var hintCycleLabel: String {
        store.carriedGroup != nil ? "Cycle hand" : "Cycle stack"
    }

    private func stringColour(_ index: Int) -> Color {
        let idx = max(0, min(index, WhiteboardStyle.stringColors.count - 1))
        return WhiteboardStyle.stringColors[idx]
    }

    private var stringAlpha: Double {
        store.stringVisibility == .dimmed ? 0.25 : 1.0
    }

    private func linkWidth(for link: Link) -> CGFloat {
        if store.selectedLinkID == link.id { return 4 }
        if store.hoveredLinkID == link.id { return 3.5 }
        return 2
    }

    @ViewBuilder
    private func linkShape(for link: Link) -> some View {
        if let geo = store.curveGeometry(for: link) {
            let curve = LinkCurve(a: geo.a, control: geo.control, b: geo.b)
            curve
                .stroke(
                    stringColour(link.colorIndex).opacity(stringAlpha),
                    style: StrokeStyle(lineWidth: linkWidth(for: link), lineCap: .round)
                )
                // A pinned end tracks its picture exactly, but only while the
                // picture is what is moving; see `linkTracksExactly`.
                .animation(
                    store.linkTracksExactly(link) ? nil : WhiteboardStyle.notePlacementAnimation,
                    value: curve
                )
        }
    }

    /// A round chip in the floating chrome. There are five of these and they
    /// differed only by symbol and action.
    private func roundChip(
        symbol: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: WhiteboardStyle.toolbarSymbolSize, weight: .semibold))
                .frame(
                    width: WhiteboardStyle.toolbarChipHeight,
                    height: WhiteboardStyle.toolbarChipHeight
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .contentShape(.circle)
        .chromeChip(in: .circle)
    }

    private var showsFieldPanel: Bool {
        store.placementMode == .field || store.selectedFieldID != nil
    }

    @ViewBuilder
    private func draftShape() -> some View {
        if let draft = store.draftPath() {
            draft.stroke(
                stringColour(store.stringColourPicked).opacity(0.6),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4])
            )
        }
    }

    private var debugLinkSummary: String {
        let total = store.links.count
        var drawable = 0
        for link in store.links.values where store.path(for: link) != nil {
            drawable += 1
        }
        let mode = String(describing: store.placementMode)
        let draft = store.linkDraftSource == nil ? "none" : "ACTIVE"
        let vis = String(describing: store.stringVisibility)
        let notes = store.noteDrawEntries.count
        return "links \(total) · drawable \(drawable) · mode \(mode) · draft \(draft) · vis \(vis) · notes \(notes)"
    }

    var body: some View {
        // The sidebar floats over the content; it does not take a column out
        // of it.
        //
        // As a column it had to reflow the whole window to appear, so showing
        // it threw the board sideways — the canvas was genuinely a different
        // width, so every note moved. Over the top, the board underneath never
        // changes size and the panel simply slides in across it, which is what
        // every other panel in the app already does.
        ZStack(alignment: .topLeading) {
            // `.clipped` stops the canvas *drawing* past its bounds — it
            // places notes with `.position`, which happily puts one at a
            // negative x when the board is panned right. It does not stop it
            // being *clicked* there, which is why notes hidden behind the
            // sidebar were still taking the click; `.contentShape` is what
            // confines hit testing to the same rectangle.
            content
                .clipped()
                .contentShape(Rectangle())

            if !isSidebarCollapsed {
                ProjectSidebarView(
                    store: store,
                    persistence: persistence,
                    documents: documents,
                    viewportSize: canvasSize,
                    onBoardContextChanged: {
                        syncStoreBoardMeta()
                        store.clearTransientStateForBoardSwitch()
                    }
                )
                .frame(width: WhiteboardStyle.sidebarWidth)
                .glassPanel(cornerRadius: WhiteboardStyle.panelCornerRadius)
                // Nothing passes through a panel.
                .contentShape(Rectangle())
                .padding(.leading, WhiteboardStyle.chromeInset)
                // The same top line as the reader's bar and the board's own
                // chip. The panel used to start below the window's buttons
                // instead, which left it sitting a good 30 points lower than
                // everything else along the top of the window; the buttons are
                // cleared inside the panel now, where only its first row has
                // to give way to them.
                .padding(.top, WhiteboardStyle.chromeTopInset)
                .padding(.bottom, WhiteboardStyle.chromeInset)
                .transition(.move(edge: .leading).combined(with: .opacity))
                .zIndex(1)
            }
        }
    }

    /// The board, or a document, with the floating chrome that belongs to it.
    ///
    /// The whole window, always: the `GeometryReader` reports the same size
    /// whether or not the sidebar is showing, so the board's world-to-screen
    /// sums never shift under it and a note stays where it was put.
    private var content: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if documents.openDocumentID == nil {
                    CanvasBackgroundView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)

                    // Fields sit behind everything: they are the ground notes stand on.
                    // This one draws itself in screen space, so it is not inside the
                    // canvas transform and its blend never scales with the zoom.
                    FieldLayerView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .allowsHitTesting(false)

                    // Images stand on the fields and sit under the notes. Also a
                    // Core Animation layer, also drawn in screen space.
                    ImageLayerView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .allowsHitTesting(false)

                    // Reshape / move surface. Its hit area is only the fields themselves,
                    // so clicks on empty canvas still reach the background below.
                    // Not while carrying. This layer's hit shape is the fields
                    // themselves, and its drag gesture claimed the click even
                    // though `beginFieldGesture` then declined it — so a pile of
                    // notes could not be put down inside a field at all.
                    if store.placementMode != .field, !store.isCarrying {
                        FieldInteractionLayer(store: store)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }

                    // A field's name belongs to the field, so it stays down here
                    // with it, under the notes standing in it.
                    ZStack(alignment: .topLeading) {
                        FieldLabelsView(store: store)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .scaleEffect(store.canvasScale , anchor: .topLeading)
                    .offset(x: store.pixelSnappedPan.width, y: store.pixelSnappedPan.height)
                    .allowsHitTesting(false)
                
                    // Select / move / resize, in screen space so the outline and
                    // handle keep a constant size at any zoom.
                    ImageInteractionLayer(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        // Likewise: a click on a picture while carrying means
                        // "put them down here", not "select the picture".
                        .allowsHitTesting(!store.isCarrying)

                    ZStack(alignment: .topLeading) {
                        let w = WhiteboardStyle.noteSize.width
                        let h = WhiteboardStyle.noteSize.height
                        ForEach(store.noteDrawEntries) { entry in
                            NoteCardView(store: store, entry: entry)
                                .frame(width: w, height: h)
                                .position(x: entry.worldTopLeft.x + w / 2, y: entry.worldTopLeft.y + h / 2)
                                .animation(WhiteboardStyle.notePlacementAnimation, value: entry.worldTopLeft)
                        }
                    }
                    .scaleEffect(store.canvasScale , anchor: .topLeading)
                    .offset(x: store.pixelSnappedPan.width, y: store.pixelSnappedPan.height)

                    // Strings, over the notes rather than under them: a string is
                    // the thing you drew between two cards, and a card that
                    // happened to be in the way used to cut it in half.
                    //
                    // Plain Shapes, not a Canvas: a Canvas clips to its own bounds,
                    // which hid links whose world coordinates fall outside the
                    // viewport rect.
                    ZStack(alignment: .topLeading) {
                        if store.stringVisibility != .hidden {
                            ForEach(Array(store.links.values)) { link in
                                linkShape(for: link)
                            }
                            draftShape()
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .scaleEffect(store.canvasScale , anchor: .topLeading)
                    .offset(x: store.pixelSnappedPan.width, y: store.pixelSnappedPan.height)
                    .allowsHitTesting(false)

                    // Draft stroke, hover falloff, selection and handles — above the
                    // notes, and likewise drawn in screen space.
                    FieldOverlayView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)

                    // Pins sit above the notes so they stay grabbable even where a
                    // note overlaps the picture; the hit area is only the pins
                    // themselves, so everything else falls through.
                    StringKnotOverlayView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)

                    PinOverlayView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    if store.placementMode == .hand, !store.isCarrying {
                        PinInteractionLayer(store: store)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }

                    // Pencil: covers the notes so a stroke can be drawn straight across them.
                    if store.placementMode == .field {
                        FieldDrawingLayer(store: store)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }

    //                ActionLogView(store: store)
                    CursorModifierFollowView(
                        cursorInRoot: store.cursorInRoot,
                        viewportSize: proxy.size,
                        shiftHeld: shiftHeld,
                        commandHeld: commandHeld,
                        optionHeld: optionHeld,
                        isEditingNote: store.editingNoteID != nil
                    )
                    .allowsHitTesting(false)

                    CursorToolBadgeView(store: store, viewportSize: proxy.size)

                    LinkLabelsView(store: store)
                        .frame(width: proxy.size.width, height: proxy.size.height)

                    if let sid = store.selectedLinkID, let link = store.links[sid],
                       let mid = store.midpoint(of: link) {
                        LinkInlineInspector(store: store, link: link)
                            .position(x: mid.x * store.canvasScale + store.pixelSnappedPan.width, y: mid.y * store.canvasScale + store.pixelSnappedPan.height)
                    }

                    // The note inspector, above the selected note.
                    if let noteID = store.selectedNoteID,
                       let note = store.activeNotesByID[noteID],
                       let entry = store.noteDrawEntries.first(where: { $0.noteID == noteID }) {
                        NoteInlineInspector(store: store, note: note)
                            .position(
                                x: (entry.worldTopLeft.x + WhiteboardStyle.noteSize.width / 2)
                                    * store.canvasScale + store.pixelSnappedPan.width,
                                y: entry.worldTopLeft.y * store.canvasScale
                                    + store.pixelSnappedPan.height - 26
                            )

                        // And what it stands for, under it. Anchored at its
                        // top so the list grows downward rather than pushing
                        // the button off the note.
                        if let resourceID = note.textResourceID {
                            NoteQuotesInspector(
                                documents: documents,
                                resourceID: resourceID,
                                isExpanded: $showingNoteQuotes
                            )
                            .position(
                                x: (entry.worldTopLeft.x + WhiteboardStyle.noteSize.width / 2)
                                    * store.canvasScale + store.pixelSnappedPan.width,
                                y: (entry.worldTopLeft.y + WhiteboardStyle.noteSize.height)
                                    * store.canvasScale + store.pixelSnappedPan.height + 26
                            )
                            .fixedSize()
                        }
                    }

                    if let field = store.field(withID: store.selectedFieldID) {
                        let box = FieldGeometry.bounds(field.ring)
                        let centre = FieldGeometry.centroid(field.ring)
                        FieldInlineInspector(store: store, field: field)
                            .position(
                                x: centre.x * store.canvasScale + store.pixelSnappedPan.width,
                                y: box.minY * store.canvasScale + store.pixelSnappedPan.height - 36
                            )
                    }
                } else if documents.openDocumentID != nil {
                    // The document takes the window. Not a panel over the
                    // board: the canvas and its event monitors leave the view
                    // tree entirely, so a scroll through a transcript cannot
                    // quietly pan a board nobody is looking at.
                    DocumentReaderView(
                        documents: documents,
                        isSidebarCollapsed: $isSidebarCollapsed,
                        onClose: { documents.closeDocument() }
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }

                VStack {
                    HStack {
                        Spacer()
                        if showsFieldPanel, documents.openDocumentID == nil {
                            FieldControlPanel(store: store)
                                .transition(
                                    .scale(scale: 0.94, anchor: .topTrailing)
                                        .combined(with: .opacity)
                                )
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, WhiteboardStyle.chromeInset)
                .padding(.top, WhiteboardStyle.chromeTopInset)
                .animation(WhiteboardStyle.panelAnimation, value: showsFieldPanel)


                // The one chip left at the top: the way back to the sidebar
                // when it is hidden, and the way to hide it when it is not.
                //
                // The board's only. A transcript has a bar of its own and the
                // toggle sits at the left of it, where Preview puts it —
                // leaving this one floating over the reader as well put a chip
                // in the middle of nothing.
                if documents.openDocumentID == nil {
                    VStack(alignment: .leading) {
                        HStack {
                            roundChip(
                                symbol: isSidebarCollapsed ? "sidebar.left" : "sidebar.leading",
                                help: isSidebarCollapsed ? "Show the sidebar" : "Hide the sidebar"
                            ) {
                                withAnimation(WhiteboardStyle.panelAnimation) {
                                    isSidebarCollapsed.toggle()
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, WhiteboardStyle.chromeInset)
                    .padding(.top, WhiteboardStyle.chromeTopInset)
                    // Out of the way of whatever is at the top left: the
                    // window's own buttons when the sidebar is away, and the
                    // sidebar itself when it is not.
                    .padding(
                        .leading,
                        isSidebarCollapsed
                            ? WhiteboardStyle.windowControlsWidth
                            : WhiteboardStyle.sidebarSpace
                    )
                }

                if documents.openDocumentID == nil {
                    // The bottom bar. The tools are centred in the window, so the
                    // right-hand group is laid over the top instead of sharing an
                    // HStack with them — a spacer between the two would push the
                    // tools off-centre by half the right group's width.
                    VStack {
                        Spacer(minLength: 0)
                        ZStack {
                            ModifierFlagsMonitor(shift: $shiftHeld, command: $commandHeld, option: $optionHeld)
                                .frame(width: 0, height: 0)
                                .allowsHitTesting(false)

                            GlassEffectContainer(spacing: WhiteboardStyle.glassContainerSpacing) {
                                HStack(spacing: WhiteboardStyle.chromeSpacing) {
                                // The hand leads the row because it is where you
                                // come back to: the note and field tools return
                                // here once they have made something, and so does
                                // Escape.
                                HandToolChip(
                                    isActive: store.placementMode == .hand,
                                    isCarrying: store.isCarrying
                                ) {
                                    store.enterHandMode()
                                }

                                ToolSwatchRow(
                                    symbols: .note,
                                    colours: WhiteboardStyle.noteBackgrounds,
                                    picked: store.noteColourPicked,
                                    isActive: store.placementMode == .note,
                                    help: "Note — click the canvas to place one (1 · 2 · 3)"
                                ) { store.pickNoteColour($0) }

                                ToolSwatchRow(
                                    symbols: .string,
                                    colours: WhiteboardStyle.stringColors,
                                    picked: store.stringColourPicked,
                                    isActive: store.placementMode == .string,
                                    help: "String — click two notes to link them (⌘1 · ⌘2 · ⌘3)"
                                ) { store.pickStringColour($0) }

                                // Picking a field colour takes up the pencil; picking a note
                                // or string colour puts it back down.
                                ToolSwatchRow(
                                    symbols: .field,
                                    colours: WhiteboardStyle.fieldFills,
                                    picked: store.fieldColourPicked,
                                    isActive: store.placementMode == .field,
                                    help: "Field — drag to draw a zone (⌥1 · ⌥2 · ⌥3)"
                                ) { store.pickFieldColour($0) }

                                }
                            }

                            HStack {
                                Spacer(minLength: 0)
                                GlassEffectContainer(spacing: WhiteboardStyle.glassContainerSpacing) {
                                    HStack(spacing: WhiteboardStyle.chromeSpacing) {
                                        Button {
                                            store.animateZoomReset(viewportSize: proxy.size)
                                        } label: {
                                            Label(
                                                "\(Int(store.canvasScale * 100))%",
                                                systemImage: "plus.magnifyingglass"
                                            )
                                            .font(.system(size: WhiteboardStyle.toolbarSymbolSize - 4, weight: .semibold))
                                            .padding(.horizontal, 14)
                                            .frame(height: WhiteboardStyle.toolbarChipHeight)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help("Reset zoom to 100% (viewport center)")
                                        .contentShape(.capsule)
                                        // The effect first, then the ID naming it.
                                        .chromeChip(in: .capsule)
                                        .glassEffectID("zoom", in: keyboardHints)

                                        roundChip(
                                            symbol: store.stringVisibility.symbolName,
                                            help: "Toggle strings: Hidden / Dimmed / Full"
                                        ) {
                                            store.cycleStringVisibility()
                                        }

                                        HomeCompassHUD(store: store, viewportSize: proxy.size)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, WhiteboardStyle.chromeInset)
                    .padding(.bottom, WhiteboardStyle.chromeInset)
                }

                // Debug HUD — toggled from the Developer menu (⇧⌘D).
                if showDebugHUD {
                    VStack {
                        Text(debugLinkSummary)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .padding(.top, 8)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "root")
            // Panels read this to stand their blur down mid-gesture.
            .dropDestination(for: CanvasDrop.self) { drops, location in
                let world = store.rootToWorld(location)
                var files: [URL] = []
                for drop in drops {
                    switch drop {
                    case .file(let url) where url.isFileURL:
                        files.append(url)
                    case .file:
                        break
                    case .libraryItem(let payload):
                        switch payload.kind {
                        case .image: store.placeImageResource(payload.resourceID, atWorld: world)
                        case .text: store.placeTextResource(payload.resourceID, atWorld: world)
                        }
                    }
                }
                if !files.isEmpty { store.importImages(from: files, atWorld: world) }
                return true
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .onChange(of: proxy.size, initial: true) { _, size in canvasSize = size }
            .background {
                // Only while the board is what the window is showing. These
                // are window-wide event monitors, not view gestures, so
                // leaving them installed let a scroll through a transcript pan
                // a board nobody was looking at, and gave the board's
                // shortcuts first refusal on every key.
                ZStack {
                    if documents.openDocumentID == nil {
                        CanvasCursorMonitor(store: store)
                        CanvasRightClickMonitor(store: store)
                        CanvasScrollPanMonitor(store: store)
                        CanvasPinchZoomMonitor(store: store)
                        CanvasKeyboardCycleMonitor(store: store)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    store.updateCursor(location)
                    if store.linkDraftSource != nil {
                        store.updateLinkDraft(to: location)
                    }
                case .ended:
                    store.hoveredLinkID = nil
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            store.attachUndoManager(undoManager)
            // Locating a use on another board switches to it, which needs the
            // same reload as clicking it in the sidebar.
            store.onBoardSwitched = {
                syncStoreBoardMeta()
                store.clearTransientStateForBoardSwitch()
            }
            // A note joining the library, or being duplicated or deleted,
            // changes the library from the persistence side.
            persistence.onLibraryChanged = { store.reloadTextResources() }
            persistence.onTextResourceEdited = { id, text in
                store.noteTextResourceEdited(id, text: text)
            }
            guard !didBootstrap else { return }
            didBootstrap = true
            store.persistence = persistence
            persistence.configure(context: modelContext)
            persistence.bootstrap()
            documents.configure(context: modelContext)
            // The library owns its lists, so coding tells it to reload rather
            // than reaching into them. Both halves: a code made while reading
            // is a new text resource, not only a new count.
            documents.onExcerptsChanged = {
                store.reloadTextResources()
                store.rebuildExcerptCounts()
            }
            // And the other way: renaming, recolouring or nesting a code in the
            // sidebar, or editing a code note on a board, has to reach the
            // codebook the sidebar is drawing.
            store.onTextResourcesChanged = { documents.loadCodes() }
            documents.setSpace(persistence.activeSpaceID)
            store.rebuildExcerptCounts()
            syncStoreBoardMeta()
            store.canvasPan = persistence.activeCanvasPan
            store.canvasScale = persistence.activeCanvasScale
        }
        .onChange(of: persistence.activeSpaceID) { _, spaceID in
            documents.setSpace(spaceID)
        }
        .onChange(of: store.selectedNoteID) { _, _ in showingNoteQuotes = false }
        // Editing a code note on a board renames the code. Catching it when the
        // editing ends rather than on the published text, which changes on
        // every keystroke and would refetch the whole codebook per character.
        .onChange(of: store.editingNoteID) { _, editing in
            if editing == nil { documents.loadCodes() }
        }
        .onChange(of: shiftHeld) { _, held in
            store.isFieldPrecisionHeld = held
        }
        .onChange(of: store.canvasPan) { _, pan in
            persistence.setCanvasPan(pan)
        }
        .onChange(of: store.activeGroups) { _, _ in
            // Notes moved, were created or deleted: field membership may have changed.
            store.rebuildFieldMembership()
        }
        .onChange(of: store.canvasScale) { _, scale in
            persistence.setCanvasScale(scale)
        }
        .onDisappear {
            persistence.flushPendingSaves()
        }
    }

    private func syncStoreBoardMeta() {
        store.activeBoardID = persistence.activeBoardID
        store.activeBoardName = persistence.activeBoardName
        // Resources are space-scoped, so the library loads before the board:
        // placements are hydrated from the resources they point at.
        store.activeSpaceID = persistence.activeSpaceID
        store.loadLibraryForActiveSpace()
        store.loadLinksForActiveBoard()
        store.loadFieldsForActiveBoard()
        store.loadImagesForActiveBoard()
        store.loadPinsForActiveBoard()
    }

}

// MARK: - Home / compass HUD

private struct CursorModifierFollowView: View {
    let cursorInRoot: CGPoint
    let viewportSize: CGSize
    let shiftHeld: Bool
    let commandHeld: Bool
    let optionHeld: Bool
    let isEditingNote: Bool

    private let indicatorWidth: CGFloat = 78
    private let indicatorHeight: CGFloat = 20
    private let cursorOffset = CGSize(width: -16, height: 4)

    private var hasVisibleModifiers: Bool {
        shiftHeld || optionHeld || commandHeld
    }

    private var indicatorX: CGFloat {
        let x = cursorInRoot.x + cursorOffset.width - (indicatorWidth / 2)
        return min(max(x, indicatorWidth / 2), viewportSize.width - (indicatorWidth / 2))
    }

    private var indicatorY: CGFloat {
        let y = cursorInRoot.y + cursorOffset.height
        return min(max(y, indicatorHeight / 2), viewportSize.height - (indicatorHeight / 2))
    }

    var body: some View {
        if hasVisibleModifiers && !isEditingNote {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                if shiftHeld {
                    Image(systemName: "shift.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                if optionHeld {
                    Image(systemName: "option")
                        .font(.system(size: 14, weight: .semibold))
                }
                if commandHeld {
                    Image(systemName: "command")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(width: indicatorWidth, alignment: .leading)
            // White, with a shadow to carry it over a light note or a picture:
            // the blue read as a control rather than as a reading of the keys.
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 1.5, y: 0.5)
            .position(x: indicatorX, y: indicatorY)
        }
    }
}

private struct HomeCompassHUD: View {
    @ObservedObject var store: WhiteboardStore
    var viewportSize: CGSize

    var body: some View {
        let onScreen = store.isContentCenterOnScreen(viewportSize: viewportSize)
        let bearing = store.bearingToContentCenter(viewportSize: viewportSize)
        let hasContent = store.contentCenterWorld() != nil

        Button {
            store.animateCenterToContent(viewportSize: viewportSize)
        } label: {
            Image(systemName: onScreen ? "viewfinder" : "location.north.fill")
                .font(.system(size: WhiteboardStyle.toolbarSymbolSize, weight: .semibold))
                .rotationEffect(onScreen ? .zero : .radians(Double(bearing ?? 0)))
                .animation(.easeInOut(duration: 0.1), value: bearing ?? 0)
                .foregroundStyle(hasContent ? Color.white : Color.gray.opacity(0.45))
                .frame(
                    width: WhiteboardStyle.toolbarChipHeight,
                    height: WhiteboardStyle.toolbarChipHeight
                )
                .contentShape(Rectangle())
        }
        .disabled(!hasContent)
        .buttonStyle(.plain)
        .help(onScreen ? "Center on content" : "Compass: tap to recenter")
        .contentShape(.circle)
        .chromeChip(in: .circle)
    }
}

/// A string's label, on the string.
///
/// Mirrors the field's label, which sits on its outline — a string with
/// something written on it should say so without being selected first. Hidden
/// while that string is selected, because its inspector opens in the same spot
/// and holds the same words in a field you can edit.
private struct LinkLabelsView: View {
    @ObservedObject var store: WhiteboardStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(store.links.values)) { link in
                if let label = link.label, !label.isEmpty,
                   store.selectedLinkID != link.id,
                   let mid = store.midpoint(of: link) {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .kerning(0.5)
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            stringColour(link.colorIndex).opacity(stringAlpha),
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                        .fixedSize()
                        .position(
                            x: mid.x * store.canvasScale + store.pixelSnappedPan.width,
                            y: mid.y * store.canvasScale + store.pixelSnappedPan.height
                        )
                        // On the same curve as the string it sits on, keyed on
                        // the world midpoint so the camera still moves it
                        // instantly. Without this the label jumped to the new
                        // middle while the string was still gliding there.
                        .animation(WhiteboardStyle.notePlacementAnimation, value: mid)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func stringColour(_ index: Int) -> Color {
        let idx = max(0, min(index, WhiteboardStyle.stringColors.count - 1))
        return WhiteboardStyle.stringColors[idx]
    }

    private var stringAlpha: Double {
        store.stringVisibility == .dimmed ? 0.25 : 1.0
    }
}

/// Quad curve whose endpoints and control point interpolate, so a string glides
/// to its new shape when a connected note is picked up or placed.
private struct LinkCurve: Shape, Equatable {
    var a: CGPoint
    var control: CGPoint
    var b: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>> {
        get {
            AnimatablePair(a.animatableData, AnimatablePair(control.animatableData, b.animatableData))
        }
        set {
            a.animatableData = newValue.first
            control.animatableData = newValue.second.first
            b.animatableData = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: a)
        p.addQuadCurve(to: b, control: control)
        return p
    }
}

private struct LinkInlineInspector: View {
    @ObservedObject var store: WhiteboardStore
    let link: Link
    @State private var labelDraft: String = ""

    var body: some View {
        HStack(spacing: 8) {
            TextField("Label", text: Binding(
                get: { link.label ?? labelDraft },
                set: { labelDraft = $0; store.setSelectedLinkLabel($0) }
            ))
            .capsuleField(width: 132)

            ForEach(0..<3) { idx in
                Button {
                    store.setSelectedLinkColor(index: idx)
                } label: {
                    Circle()
                        .fill(WhiteboardStyle.stringColors[idx])
                        .colourDot(isSelected: link.colorIndex == idx)
                }
                .buttonStyle(.plain)
            }

            Button(role: .destructive) {
                store.deleteSelectedLink()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassCapsule()
    }
}
