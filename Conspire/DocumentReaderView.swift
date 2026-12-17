//
//  DocumentReaderView.swift
//  Conspire
//

import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

/// The reading surface: one document, whole, and the bar you code it with.
///
/// It takes the window rather than floating over the board, because reading a
/// transcript is not something done out of the corner of an eye. The chrome
/// stays — the boards panel is how you get back.
struct DocumentReaderView: View {
    @ObservedObject var documents: DocumentStore
    @Binding var isSidebarCollapsed: Bool
    let onClose: () -> Void

    /// A measured reading column. Transcript lines set to the full width of a
    /// large display are tiring in exactly the way a wall of text is, and the
    /// eye loses the line on the way back. How wide is the reader's own: see
    /// `ReaderTypography.columnWidth`.
    private var columnWidth: CGFloat { typography.columnWidth() }

    /// Colour on the text itself, or one neutral wash with the colour left to
    /// the gutter. Stored, because it is a way of working rather than a
    /// setting: some passes want to see the shape of one code across a
    /// transcript, and some want to read what the participant said.
    @AppStorage("colourCodedText") private var colourCodedText: Bool = false
    @AppStorage("typewriterScroll") private var typewriterScroll: Bool = true
    @AppStorage("blockCursor") private var blockCursor: Bool = true
    @AppStorage("smoothTypewriterScroll") private var smoothScrolling: Bool = true
    @AppStorage("readerReadingAnchor") private var readingAnchor: Double = Double(TypewriterScroll.defaultAnchor)
    @State private var showingKeys = false
    @State private var showingType = false
    /// Measured rather than assumed: the bar grows with the type size, and the
    /// text has to be inset by however tall it actually is.
    @State private var barHeight: CGFloat = WhiteboardStyle.toolbarChipHeight
    /// The bar gets out of the way while you read and comes back when you
    /// reach for it. Reading a transcript is the long part of the work and a
    /// row of controls hanging over the words is a row of controls you are
    /// reading past; a pointer anywhere in the empty band at the top brings it
    /// straight back.
    @State private var barDismissed = false
    @State private var pointerAtTop = false
    @State private var greetingTask: Task<Void, Never>?
    /// When the document opened. Opening one moves the cursor to the top,
    /// which arrives here as a cursor move and would put the bar away in the
    /// same breath as showing it — so cursor moves in the first moments do not
    /// count as working in the text.
    @State private var openedAt: Date = .distantPast

    @AppStorage("readerFace") private var readerFace: String = ReaderTypeface.system.rawValue
    @AppStorage("readerSize") private var readerSize: Double = 15
    @AppStorage("readerLineSpacing") private var readerLineSpacing: Double = 1.4
    @AppStorage("readerLetterSpacing") private var readerLetterSpacing: Double = 0
    @AppStorage("readerMeasure") private var readerMeasure: Double = 78

    private var typography: ReaderTypography {
        ReaderTypography(
            face: ReaderTypeface(rawValue: readerFace) ?? .system,
            size: CGFloat(readerSize),
            lineSpacing: CGFloat(readerLineSpacing),
            letterSpacing: CGFloat(readerLetterSpacing),
            charactersPerLine: CGFloat(readerMeasure)
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .bottom) {
                if let documentID = documents.openDocumentID {
                    DocumentTextView(
                        documentID: documentID,
                        text: documents.openDocumentText,
                        excerpts: documents.excerpts,
                        colourIndices: colourIndices,
                        highlightedCodeID: documents.highlightedCodeID,
                        colourCoded: colourCodedText,
                        reveal: documents.reveal,
                        focusToken: documents.readerFocusToken,
                        typewriter: typewriterScroll,
                        blockCursor: blockCursor,
                        smoothScrolling: smoothScrolling,
                        readingAnchor: CGFloat(readingAnchor),
                        typography: typography,
                        topInset: topInset,
                        command: documents.command,
                        onSelectionChange: { range, fromKeyboard in
                            documents.selectionFromKeyboard = fromKeyboard
                            documents.selection = range
                        },
                        onCaretMove: { documents.caret = $0 },
                        onRequestCodingFocus: { documents.requestCodingFocus() }
                    )
                    .frame(maxWidth: columnWidth)
                    .frame(maxWidth: .infinity)
                }

                // Floating, over the words rather than beneath them, and gone
                // the moment there is nothing to say about.
                if showsCodingBar {
                    CodingBar(documents: documents)
                        .frame(maxWidth: 680)
                        .padding(.bottom, WhiteboardStyle.chromeInset)
                        .padding(.horizontal, WhiteboardStyle.chromeInset)
                        .transition(
                            .move(edge: .bottom).combined(with: .opacity)
                        )
                }
            }
            .animation(WhiteboardStyle.panelAnimation, value: showsCodingBar)
            // The reading column centres in whatever the sidebar leaves.
            //
            // The board can let the panel float across it, because a board is
            // a place and you can move it out from under the panel. A column
            // of text is not: words behind the sidebar are words you cannot
            // read. The column keeps its width, so showing the sidebar slides
            // the text across without reflowing a line of it.
            .padding(.leading, isSidebarCollapsed ? 0 : WhiteboardStyle.sidebarSpace)

            // The band the bar lives in. The transcript is inset out of it,
            // so nothing is hidden behind this and it costs no clicks.
            Color.clear
                .frame(height: topInset)
                .contentShape(Rectangle())
                .onHover { pointerAtTop = $0 }

            // Floating over the words, the way Preview's does — but over the
            // reading column rather than the whole window, because a title at
            // the far left of a wide display has nothing to do with text
            // measured to the middle of it.
            header
                .padding(.horizontal, WhiteboardStyle.chromeInset)
                .padding(.top, WhiteboardStyle.chromeTopInset)
                .padding(
                    .leading,
                    isSidebarCollapsed
                        ? WhiteboardStyle.windowControlsWidth
                        : WhiteboardStyle.sidebarSpace
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    barHeight = height - WhiteboardStyle.chromeTopInset
                }
                .onHover { pointerAtTop = $0 }
                .opacity(barShown ? 1 : 0)
                .allowsHitTesting(barShown)
                .animation(.easeOut(duration: 0.16), value: barShown)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        // Working in the text puts the bar away.
        .onChange(of: documents.caret) { _, _ in dismissBar() }
        .onChange(of: documents.selection) { _, _ in dismissBar() }
        .onChange(of: documents.openDocumentID) { _, id in
            if id != nil { greet() }
        }
        .onAppear { greet() }
        .onDisappear { greetingTask?.cancel() }
    }

    /// A few seconds of bar when a document opens, then out of the way.
    ///
    /// Without it the bar is only ever summoned by a pointer at the top of the
    /// window, which nobody would guess at. Showing it once at the start says
    /// where it lives and then leaves you to read.
    private func greet() {
        greetingTask?.cancel()
        openedAt = .now
        barDismissed = false
        greetingTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            barDismissed = true
        }
    }

    private func dismissBar() {
        // The cursor landing at the top of a freshly opened document is the
        // opening itself, not somebody reading.
        guard Date().timeIntervalSince(openedAt) > 0.6 else { return }
        greetingTask?.cancel()
        barDismissed = true
    }

    private var barShown: Bool {
        pointerAtTop || showingKeys || showingType || !barDismissed
    }

    /// The empty band kept at the top of the transcript for the bar. Held
    /// whether or not the bar is showing: reflowing a page of text every time
    /// a toolbar fades would be far worse than a margin.
    private var topInset: CGFloat {
        WhiteboardStyle.chromeTopInset + barHeight + WhiteboardStyle.chromeInset
    }

    private var showsCodingBar: Bool {
        if documents.selection != nil { return true }
        if let caret = documents.caret { return !documents.excerptsAt(caret).isEmpty }
        return false
    }

    /// Looked up once per render rather than per excerpt: the gutter asks for
    /// a colour for every bar it draws.
    private var colourIndices: [UUID: Int] {
        Dictionary(
            documents.codes.map { ($0.id, $0.colourIndex) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The reader's bar.
    ///
    /// Built from the board's own chrome rather than a vocabulary of its own:
    /// the same chip height, the same symbol size, the same glass, grouped in
    /// the same container. The reader had its own smaller buttons and reading
    /// the two screens side by side made the app look like two applications.
    ///
    /// Each group is one glass capsule with hairlines inside it, which is how
    /// Preview gathers its controls — and it keeps the house rule, because the
    /// capsule is the glass and the buttons in it are not.
    private var header: some View {
        GlassEffectContainer(spacing: WhiteboardStyle.glassContainerSpacing) {
            HStack(spacing: WhiteboardStyle.chromeSpacing) {
                chip(
                    symbol: isSidebarCollapsed ? "sidebar.left" : "sidebar.leading",
                    help: isSidebarCollapsed ? "Show the sidebar" : "Hide the sidebar"
                ) {
                    withAnimation(WhiteboardStyle.panelAnimation) {
                        isSidebarCollapsed.toggle()
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(documents.openDocumentName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(Self.summaryLabel(
                        characters: documents.openDocumentText.utf16.count,
                        excerpts: documents.excerpts.count
                    ))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(height: WhiteboardStyle.toolbarChipHeight)
                .frame(minWidth: 60, maxWidth: 230, alignment: .leading)
                .contentShape(.capsule)
                .chromeChip(in: .capsule)
                .layoutPriority(0)

                Spacer(minLength: 6)

                if let codeID = documents.highlightedCodeID,
                   let code = documents.code(withID: codeID) {
                    Button {
                        documents.highlightedCodeID = nil
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(WhiteboardStyle.codeColour(code.colourIndex))
                                .frame(width: 8, height: 8)
                            Text(code.text)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: WhiteboardStyle.toolbarChipHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop picking this code out")
                    .contentShape(.capsule)
                    .chromeChip(in: .capsule)
                }

                group {
                    barButton(.sentenceStart, symbol: "arrow.left.to.line")
                    hairline
                    barButton(.selectSentence, symbol: "text.line.first.and.arrowtriangle.forward")
                    hairline
                    barButton(.sentenceEnd, symbol: "arrow.right.to.line")
                    hairline
                    barButton(.wordBack, symbol: "chevron.left")
                    hairline
                    barButton(.wordForward, symbol: "chevron.right")
                }
                .layoutPriority(1)

                group {
                    toggleButton(
                        symbol: "textformat.size",
                        isOn: showingType,
                        help: "How the transcript is set"
                    ) { showingType.toggle() }
                    .popover(isPresented: $showingType, arrowEdge: .bottom) { typePanel }
                    hairline
                    toggleButton(
                        symbol: typewriterScroll ? "text.aligncenter" : "text.justify.left",
                        isOn: typewriterScroll,
                        help: typewriterScroll
                            ? "Typewriter scrolling: the cursor's line stays in the middle"
                            : "Typewriter scrolling off: the text scrolls only at the edges"
                    ) { typewriterScroll.toggle() }
                    hairline
                    toggleButton(
                        symbol: colourCodedText ? "paintpalette.fill" : "paintpalette",
                        isOn: colourCodedText,
                        help: colourCodedText
                            ? "Colour the text by code — off leaves the colour to the gutter"
                            : "Colour the text by code"
                    ) { colourCodedText.toggle() }
                    hairline
                    toggleButton(
                        symbol: "keyboard",
                        isOn: showingKeys,
                        help: "The keys for moving and selecting"
                    ) { showingKeys.toggle() }
                    .popover(isPresented: $showingKeys, arrowEdge: .bottom) { keyReference }
                }
                .layoutPriority(1)

                Button(action: onClose) {
                    Label("Board", systemImage: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: WhiteboardStyle.toolbarChipHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back to the board")
                .contentShape(.capsule)
                .chromeChip(in: .capsule)
            }
        }
    }

    /// A round chip, the board's exact one.
    private func chip(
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

    /// Several controls sharing one capsule.
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0) { content() }
            .frame(height: WhiteboardStyle.toolbarChipHeight)
            .contentShape(.capsule)
            .chromeChip(in: .capsule)
    }

    /// The hairline between two controls in a group. Not a `Divider`, which
    /// stretches to the full height of the row it is in.
    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 18)
    }

    private func barButton(_ command: ReaderCommand, symbol: String) -> some View {
        Button {
            documents.send(command)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: WhiteboardStyle.toolbarSymbolSize - 3, weight: .semibold))
                .frame(width: 38, height: WhiteboardStyle.toolbarChipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(command.label) (\(command.key))")
    }

    private func toggleButton(
        symbol: String,
        isOn: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: WhiteboardStyle.toolbarSymbolSize - 3, weight: .semibold))
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                .frame(width: 38, height: WhiteboardStyle.toolbarChipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// How the transcript is set. Live: everything here re-lays the text as it
    /// moves, because choosing a leading from a number rather than from the
    /// page in front of you is guesswork.
    private var typePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Face").font(.system(size: 11, weight: .semibold))
                Picker("", selection: $readerFace) {
                    ForEach(ReaderTypeface.available) { face in
                        Text(face.label).tag(face.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                Text(
                    (ReaderTypeface(rawValue: readerFace) ?? .system).note
                )
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            }

            typeSlider(
                "Size",
                value: $readerSize,
                range: ReaderTypography.sizeRange,
                step: 0.5,
                format: { "\(Int($0.rounded())) pt" }
            )
            typeSlider(
                "Line spacing",
                value: $readerLineSpacing,
                range: ReaderTypography.lineSpacingRange,
                step: 0.05,
                format: { String(format: "%.2f×", $0) }
            )
            typeSlider(
                "Letter spacing",
                value: $readerLetterSpacing,
                range: ReaderTypography.letterSpacingRange,
                step: 0.1,
                format: { String(format: "%.1f pt", $0) }
            )
            typeSlider(
                "Reading line",
                value: $readingAnchor,
                range: TypewriterScroll.anchorRange,
                step: 0.01,
                format: { "\(Int($0 * 100))% down" }
            )
            typeSlider(
                "Line width",
                value: $readerMeasure,
                range: ReaderTypography.measureRange,
                step: 1,
                format: { "\(Int($0)) characters" }
            )

            Divider()

            Button("Back to the defaults") {
                readerFace = ReaderTypeface.system.rawValue
                readerSize = 15
                readerLineSpacing = 1.4
                readerLetterSpacing = 0
                readerMeasure = 78
                readingAnchor = Double(TypewriterScroll.defaultAnchor)
            }
            .font(.system(size: 11))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 260)
    }

    private func typeSlider(
        _ label: String,
        value: Binding<Double>,
        range: ClosedRange<CGFloat>,
        step: Double,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: value,
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: step
            )
            .controlSize(.small)
        }
    }

    /// Everything the left hand can do, in one card.
    private var keyReference: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Moving through the text")
                .font(.system(size: 11, weight: .semibold))
            ForEach(ReaderCommand.allCases, id: \.self) { command in
                HStack(spacing: 8) {
                    Text(command.key)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .frame(minWidth: 34)
                        .padding(.vertical, 2)
                        .insetControl(minimumRadius: 5, fill: 0.10)
                    Text(command.label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
            Divider().padding(.vertical, 2)
            Toggle("Block cursor", isOn: $blockCursor)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
            Toggle("Glide to the cursor", isOn: $smoothScrolling)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .disabled(!typewriterScroll)
                .help(typewriterScroll
                    ? "Animate the page as the cursor steps a line"
                    : "Only applies with typewriter scrolling on")
            Divider().padding(.vertical, 2)
            ForEach(
                [
                    ("return", "Type a code for the selection"),
                    ("esc", "Back to the text, then drop the selection"),
                ],
                id: \.0
            ) { key, meaning in
                HStack(spacing: 8) {
                    Text(key)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .frame(minWidth: 34)
                        .padding(.vertical, 2)
                        .insetControl(minimumRadius: 5, fill: 0.10)
                    Text(meaning)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(width: 290)
    }

    static func summaryLabel(characters: Int, excerpts: Int) -> String {
        let length = characters.formatted(.number.grouping(.automatic))
        guard excerpts > 0 else { return "\(length) characters" }
        let word = excerpts == 1 ? "excerpt" : "excerpts"
        return "\(length) characters · \(excerpts) \(word)"
    }
}

// MARK: - The text

/// A read-only `NSTextView`, because nothing in SwiftUI will carry an hour of
/// transcript and let you select across it.
///
/// TextKit 2 (`usingTextLayoutManager: true`) for the viewport-only layout:
/// the whole document is in the store, but only what is on screen is laid out,
/// which is the difference between a scroll that keeps up and one that does
/// not. It is also what the gutter measures against.
struct DocumentTextView: NSViewRepresentable {
    let documentID: UUID
    let text: String
    let excerpts: [Excerpt]
    let colourIndices: [UUID: Int]
    let highlightedCodeID: UUID?
    let colourCoded: Bool
    let reveal: DocumentStore.Reveal?
    let focusToken: Int
    let typewriter: Bool
    let blockCursor: Bool
    let smoothScrolling: Bool
    let readingAnchor: CGFloat
    let typography: ReaderTypography
    let topInset: CGFloat
    let command: DocumentStore.CommandRequest?
    let onSelectionChange: (NSRange?, Bool) -> Void
    let onCaretMove: (Int) -> Void
    let onRequestCodingFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject {
        /// What the tint was drawn from, so it is only redone when something
        /// about it actually changed.
        var renderedTint: TintKey?
        var renderedReveal: DocumentStore.Reveal?

        struct TintKey: Equatable {
            let excerpts: [Excerpt]
            let highlighted: UUID?
            let colourCoded: Bool
        }
        /// What is on screen, so a redraw for any other reason does not throw
        /// the text away and lose the selection and scroll position with it.
        var renderedDocumentID: UUID?
        var boundsObserver: NSObjectProtocol?
        var viewportObserver: NSObjectProtocol?
        var renderedFocusToken = 0
        var renderedCommand: DocumentStore.CommandRequest?
        var renderedTypography: String?

        deinit {
            for observer in [boundsObserver, viewportObserver].compactMap({ $0 }) {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ReaderTextView(usingTextLayoutManager: true)
        textView.isEditable = false
        textView.isSelectable = true
        // The same neutral white the cursor wears, so that arming a selection
        // and making one look like one act rather than two.
        textView.selectedTextAttributes = [.backgroundColor: NSColor.clear]
        textView.isRichText = false
        textView.allowsUndo = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: ReaderTextView.restingInset)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        // ⌘F, for free, and the thing anybody opening a transcript reaches for
        // first.
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        // The bar floats over the text, so the inset is ours to set and the
        // window's safe area must not also be added to it.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = textView

        let ruler = ExcerptRulerView(scrollView: scroll, orientation: .verticalRuler)
        ruler.clientView = textView
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        // The ruler has to redraw as the text moves under it; scrolling does
        // not redraw it on its own.
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scroll.contentView,
            queue: .main
        ) { [weak ruler] _ in
            ruler?.needsDisplay = true
        }

        // Typewriter padding is half a viewport, so it has to be redone
        // whenever the viewport changes. Watching the clip view's frame rather
        // than the text view's own, which changes as a consequence of setting
        // the padding and would chase its own tail.
        scroll.contentView.postsFrameChangedNotifications = true
        context.coordinator.viewportObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: scroll.contentView,
            queue: .main
        ) { [weak textView] _ in
            textView?.viewportChanged()
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? ReaderTextView else { return }
        textView.onSelectionChange = onSelectionChange
        textView.onCaretMove = onCaretMove
        textView.onRequestCodingFocus = onRequestCodingFocus
        textView.typewriterScrolling = typewriter
        textView.blockCursor = blockCursor
        textView.smoothScrolling = smoothScrolling
        textView.readerFont = typography.font
        textView.readingAnchor = readingAnchor
        textView.topContentInset = topInset
        // Only when it has actually changed. Assigning `contentInsets` makes
        // the scroll view re-tile and settle on a new origin, so doing it on
        // every update meant anything that re-rendered the reader nudged the
        // page — which is why pressing Return to apply a code moved the text.
        if abs(scroll.contentInsets.top - topInset) > 0.5 {
            scroll.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        }

        // Re-setting the attributes rather than the string: the words have not
        // changed, and replacing them would throw away the selection and the
        // cursor in the middle of a reading pass.
        if context.coordinator.renderedTypography != typography.identity {
            context.coordinator.renderedTypography = typography.identity
            let whole = NSRange(location: 0, length: textView.textStorage?.length ?? 0)
            textView.textStorage?.setAttributes(typography.attributes(), range: whole)
            // The highlights were painted over the old attributes and have to
            // go back on.
            context.coordinator.renderedTint = nil
            textView.needsDisplay = true
            scroll.verticalRulerView?.needsDisplay = true
        }

        if context.coordinator.renderedDocumentID != documentID {
            context.coordinator.renderedDocumentID = documentID
            context.coordinator.renderedTint = nil
            textView.textStorage?.setAttributedString(
                Self.attributed(text, typography: typography)
            )
            context.coordinator.renderedTypography = typography.identity
            textView.scroll(NSPoint(x: 0, y: 0))
            textView.moveCaret(to: 0)
            // A document you have just opened should take the keys, so the
            // first thing you press moves through it.
            DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        }

        // Escape in the code field asks for the keys back.
        if context.coordinator.renderedFocusToken != focusToken {
            context.coordinator.renderedFocusToken = focusToken
            if focusToken > 0 {
                DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
            }
        }

        let key = Coordinator.TintKey(
            excerpts: excerpts, highlighted: highlightedCodeID, colourCoded: colourCoded
        )
        if context.coordinator.renderedTint != key {
            context.coordinator.renderedTint = key
            Self.applyTint(
                excerpts,
                to: textView,
                colourIndices: colourIndices,
                highlighted: highlightedCodeID,
                colourCoded: colourCoded
            )
            if let ruler = scroll.verticalRulerView as? ExcerptRulerView {
                ruler.bars = Self.bars(for: excerpts, colourIndices: colourIndices)
                ruler.ruleThickness = WhiteboardStyle.codeGutterWidth(
                    lanes: ExcerptLayout.laneCount(for: excerpts)
                )
                ruler.needsDisplay = true
            }
        }

        // A button in the header, doing exactly what the key does.
        if let command, context.coordinator.renderedCommand != command {
            context.coordinator.renderedCommand = command
            textView.window?.makeFirstResponder(textView)
            textView.perform(command.command)
        }

        // Asked for from the sidebar: put these words on screen and select
        // them, so the coding bar opens on what was clicked.
        if let reveal, context.coordinator.renderedReveal != reveal {
            context.coordinator.renderedReveal = reveal
            let whole = NSRange(location: 0, length: textView.textStorage?.length ?? 0)
            let target = NSIntersectionRange(reveal.range, whole)
            guard target.length > 0 else { return }
            textView.reveal(target)
            textView.showFindIndicator(for: target)
        }
    }

    static func bars(
        for excerpts: [Excerpt], colourIndices: [UUID: Int]
    ) -> [ExcerptRulerView.Bar] {
        let lanes = ExcerptLayout.lanes(for: excerpts)
        return excerpts.map { excerpt in
            ExcerptRulerView.Bar(
                range: excerpt.range,
                lane: lanes[excerpt.id] ?? 0,
                colour: NSColor(
                    WhiteboardStyle.codeColour(colourIndices[excerpt.textResourceID] ?? 0)
                )
            )
        }
    }

    /// Three ways to draw the same excerpts.
    ///
    /// **Neutral** is one wash that deepens where codes overlap. A colour per
    /// code cannot be drawn this way — backgrounds do not blend, so the last
    /// one painted wins and everything under it vanishes — and this at least
    /// never lies: it says "coded, and this much", and leaves which codes to
    /// the gutter, where overlapping things can sit side by side.
    ///
    /// **Coloured** paints each excerpt in its code's colour anyway, longest
    /// first so a short code inside a long one is still on top. It is the
    /// honest trade: easier to read at a glance, and quietly wrong about what
    /// is underneath. That is why it is a switch and not the default.
    ///
    /// **Focused** is one code picked out of the rest, which is the view that
    /// answers "is this code one thing or two".
    static func applyTint(
        _ excerpts: [Excerpt],
        to textView: NSTextView,
        colourIndices: [UUID: Int],
        highlighted: UUID?,
        colourCoded: Bool
    ) {
        guard let storage = textView.textStorage else { return }
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: whole)

        func paint(_ range: NSRange, _ colour: NSColor) {
            let clamped = NSIntersectionRange(range, whole)
            guard clamped.length > 0 else { return }
            storage.addAttribute(.backgroundColor, value: colour, range: clamped)
        }

        if let highlighted {
            for excerpt in ExcerptLayout.paintOrder(excerpts) {
                let isIt = excerpt.textResourceID == highlighted
                paint(
                    excerpt.range,
                    isIt
                        ? NSColor(
                            WhiteboardStyle.codeColour(colourIndices[highlighted] ?? 0)
                        ).withAlphaComponent(0.38)
                        : NSColor.labelColor.withAlphaComponent(0.05)
                )
            }
        } else if colourCoded {
            for excerpt in ExcerptLayout.paintOrder(excerpts) {
                paint(
                    excerpt.range,
                    NSColor(
                        WhiteboardStyle.codeColour(colourIndices[excerpt.textResourceID] ?? 0)
                    ).withAlphaComponent(0.24)
                )
            }
        } else {
            for run in ExcerptLayout.tintRuns(for: excerpts) {
                let alpha = min(
                    WhiteboardStyle.codeTintBase
                        + WhiteboardStyle.codeTintPerDepth * Double(run.depth - 1),
                    WhiteboardStyle.codeTintCeiling
                )
                paint(run.range, NSColor.labelColor.withAlphaComponent(alpha))
            }
        }
        storage.endEditing()
    }

    /// The document's own words, in one style.
    ///
    /// Deliberately no parsing: a speaker's name and a timestamp are just the
    /// characters at the start of a line, and this draws them as such. Reading
    /// anything into them is a later version's job, and because the text can
    /// never change, doing it later cannot invalidate an excerpt taken now.
    static func attributed(_ text: String, typography: ReaderTypography) -> NSAttributedString {
        NSAttributedString(string: text, attributes: typography.attributes())
    }
}

/// A text view you move through with the left hand.
///
/// The keys are the point of it. Reading a transcript and coding it are the
/// same activity, and having to reach for the mouse to mark every passage is
/// what makes a long coding session tiring. So there is a cursor here that
/// moves without editing anything — which this view has to draw itself,
/// because a text view that cannot be edited has no insertion point to show.
///
/// There are no modes. The document cannot be typed into, so the only thing
/// that ever wants letters is the code field, and that has to be asked for
/// with Return — at which point it holds the keys until Escape hands them
/// back. That is the whole of the state.
/// One move through the text. The keys and the buttons both end up here, so
/// there is one definition of what "next sentence" means and not two.
enum ReaderCommand: String, CaseIterable {
    case characterBack, characterForward
    case wordBack, wordForward
    case lineUp, lineDown
    case sentenceStart, sentenceEnd, selectSentence
    case toggleSelecting

    /// The key that does it, for the reference card.
    var key: String {
        switch self {
        case .characterBack: return "J"
        case .characterForward: return "K"
        case .wordBack: return "H"
        case .wordForward: return "L"
        case .lineUp: return "N"
        case .lineDown: return "M"
        case .sentenceStart: return "U"
        case .sentenceEnd: return "I"
        case .selectSentence: return "Y"
        case .toggleSelecting: return "space"
        }
    }

    var label: String {
        switch self {
        case .characterBack: return "Back a character"
        case .characterForward: return "On a character"
        case .wordBack: return "Back a word"
        case .wordForward: return "On a word"
        case .lineUp: return "Up a line"
        case .lineDown: return "Down a line"
        case .sentenceStart: return "To the start of the sentence"
        case .sentenceEnd: return "To the end of the sentence"
        case .selectSentence: return "Select this sentence"
        case .toggleSelecting: return "Start or drop a selection"
        }
    }
}

final class ReaderTextView: NSTextView {
    var onCaretMove: ((Int) -> Void)?
    var onSelectionChange: ((NSRange?, Bool) -> Void)?
    var onRequestCodingFocus: (() -> Void)?

    /// Where the cursor is. Its own value rather than the selection's, because
    /// while a selection is being built the cursor is at the end being moved
    /// and the selection is everything back to where it started.
    private(set) var caret: Int = 0
    /// Set by the spacebar: where a selection started. nil means the keys are
    /// just moving around.
    /// Where a selection started, if the spacebar has armed one. Redraws when
    /// it changes: the cursor's colour is how that is announced.
    private var anchor: Int? {
        didSet { if (anchor == nil) != (oldValue == nil) { needsDisplay = true } }
    }
    /// Whether the last selection came from the keyboard, so the coding bar
    /// knows not to steal the keys back mid-motion.
    private var lastMoveWasKeyboard = false
    /// The x the cursor is aiming for while it travels up and down, so a run
    /// of line moves across ragged text keeps its column instead of creeping
    /// leftward one short line at a time.
    private var goalColumn: CGFloat?

    /// Typewriter scrolling: the line the cursor is on is held at the middle of
    /// the window and the text moves under it, rather than the cursor
    /// travelling down a page that only scrolls when it reaches the bottom.
    ///
    /// Reading a transcript closely is done a line at a time, and a line at the
    /// middle of the window has context above and below it. The usual
    /// behaviour puts the line you are working on wherever it happens to land,
    /// which near the bottom edge means coding a sentence with nothing visible
    /// after it.
    /// A block standing on the character, rather than a bar between two of
    /// them. The cursor does not edit anything, so it is pointing at a
    /// character rather than at a gap — which is what a block says and a bar
    /// does not.
    var blockCursor = false {
        didSet { if blockCursor != oldValue { needsDisplay = true } }
    }

    /// Whether a step of a line glides or cuts. See `centreOnCaret`.
    var smoothScrolling = true

    /// What the document is set in. The marks are drawn from its metrics
    /// rather than from the layout, so they are the height of the letters and
    /// not the height of the line box the letters sit in.
    var readerFont: NSFont = .systemFont(ofSize: 14) {
        didSet { if readerFont != oldValue { needsDisplay = true } }
    }

    /// How tall a character is: the ascender above the baseline and the
    /// descender below it, and nothing else.
    ///
    /// The line box is taller than this — it carries the line spacing — so a
    /// mark drawn to the line box is noticeably bigger than the letters it is
    /// marking, which is what made the block cursor look oversized beside a
    /// selection.
    var characterHeight: CGFloat { ReaderMarks.characterHeight(of: readerFont) }

    /// The band the letters themselves occupy on a line, given where that
    /// line's baseline falls.
    private func characterBand(x: CGFloat, width: CGFloat, baseline: CGFloat) -> NSRect {
        ReaderMarks.characterBand(x: x, width: width, baseline: baseline, font: readerFont)
    }

    /// Where down the clear band the line being read sits.
    var readingAnchor: CGFloat = TypewriterScroll.defaultAnchor {
        didSet {
            guard abs(oldValue - readingAnchor) > 0.001 else { return }
            refreshTypewriterPadding()
            centreOnCaret()
        }
    }

    /// How much of the top of the window the floating bar is over. The text
    /// scrolls under it on purpose; the cursor should not be parked there.
    var topContentInset: CGFloat = 0 {
        didSet {
            guard abs(topContentInset - oldValue) > 0.5 else { return }
            refreshTypewriterPadding()
            centreOnCaret()
        }
    }

    /// The band of window that is actually clear of chrome.
    private var visibleHeight: CGFloat {
        guard let clip = enclosingScrollView?.contentView else { return 0 }
        return max(clip.bounds.height - topContentInset, 1)
    }

    var typewriterScrolling = false {
        didSet {
            guard typewriterScrolling != oldValue else { return }
            refreshTypewriterPadding()
            centreOnCaret()
        }
    }

    /// The top and bottom padding needed so the first and last lines can reach
    /// the middle of the window at all.
    ///
    /// Without it there is nothing above the first line to scroll away, so the
    /// opening screenful stays put while the cursor walks down it — the one
    /// place a reader most wants the behaviour to be consistent, because it is
    /// where they start.
    private func refreshTypewriterPadding() {
        let wanted: CGFloat
        if typewriterScrolling, enclosingScrollView?.contentView != nil {
            wanted = TypewriterScroll.padding(
                forVisibleHeight: visibleHeight,
                resting: Self.restingInset,
                anchor: readingAnchor
            )
        } else {
            wanted = Self.restingInset
        }
        guard abs(textContainerInset.height - wanted) > 0.5 else { return }
        textContainerInset = NSSize(width: textContainerInset.width, height: wanted)
        needsDisplay = true
    }

    static let restingInset: CGFloat = 8

    /// Called when the window changes size: the padding is half a viewport, so
    /// it is wrong the moment the viewport is not what it was.
    func viewportChanged() {
        refreshTypewriterPadding()
        centreOnCaret()
    }

    /// Puts the cursor's line in the middle of the window, as far as the
    /// document allows.
    ///
    /// `animated` is for a move the reader made: stepping a line should look
    /// like the page sliding, not like it cut. Everything else — the window
    /// resizing, the mode being switched on — arrives at the right place
    /// without a journey.
    private func centreOnCaret(animated: Bool = false) {
        guard typewriterScrolling,
              let scrollView = enclosingScrollView,
              let geometry = caretGeometry()
        else { return }

        let clip = scrollView.contentView
        let y = TypewriterScroll.offset(
            caretMiddle: geometry.bar.midY + textContainerInset.height,
            viewportHeight: clip.bounds.height,
            documentHeight: frame.height,
            topInset: topContentInset,
            anchor: readingAnchor
        )

        let from = chaseTarget ?? clip.bounds.origin.y
        guard abs(from - y) > 0.5 else { return }
        let target = NSPoint(x: clip.bounds.origin.x, y: y)

        // Not for a jump. Sliding smoothly across four hundred lines to a quote
        // in another part of the transcript is a long wait for no information:
        // the animation is there to show that the page moved by a line, and
        // past a few lines it stops saying that and starts costing time.
        let isAHop = abs(from - y) <= geometry.lineHeight * TypewriterScroll.animatedLines

        guard animated, isAHop, smoothScrolling, !Self.motionIsReduced else {
            stopChasing()
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
            return
        }

        chase(to: y)
    }

    // MARK: - Chasing the cursor

    /// The page follows the cursor instead of performing a journey to it.
    ///
    /// There used to be one animation per move, which is what made this
    /// judder: hold a motion key down and each press cancelled a half-finished
    /// slide and began another from wherever that had reached, so the page
    /// lurched at the key repeat rate. Line spacing made it worse only because
    /// a taller line is a longer slide to interrupt.
    ///
    /// A single follower running on the display's own clock has no such seam.
    /// Moving the cursor moves the target; the page is always closing whatever
    /// distance is left, and a target that moves mid-flight just changes where
    /// it is heading.
    private var follower: CADisplayLink?
    private var chaseTarget: CGFloat?
    private var lastTick: CFTimeInterval = 0

    private func chase(to y: CGFloat) {
        chaseTarget = y
        guard follower == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(advanceChase))
        link.add(to: .main, forMode: .common)
        follower = link
    }

    func stopChasing() {
        follower?.invalidate()
        follower = nil
        chaseTarget = nil
    }

    @objc private func advanceChase(_ link: CADisplayLink) {
        guard let scrollView = enclosingScrollView, let target = chaseTarget else {
            stopChasing()
            return
        }
        let clip = scrollView.contentView
        let now = CACurrentMediaTime()
        // A frame the app missed must not teleport the page: the step is
        // capped at a long frame's worth of catching up.
        let elapsed = min(now - lastTick, 1.0 / 20)
        lastTick = now

        let current = clip.bounds.origin.y
        let next: CGFloat
        if abs(target - current) <= 0.5 {
            next = target
            stopChasing()
        } else {
            next = TypewriterScroll.chased(from: current, to: target, over: elapsed)
        }

        clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: next))
        scrollView.reflectScrolledClipView(clip)
    }

    /// A hand on the trackpad wins. Chasing a cursor the reader has stopped
    /// looking at would be the page arguing with them.
    override func scrollWheel(with event: NSEvent) {
        stopChasing()
        super.scrollWheel(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopChasing() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Someone who has asked the system for less movement has asked for this
    /// too.
    private static var motionIsReduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Either centring, or the ordinary business of keeping the cursor on
    /// screen — never both, because they would fight over the same scroll.
    private func revealCaret(_ range: NSRange) {
        if typewriterScrolling {
            centreOnCaret(animated: true)
        } else {
            scrollRangeToVisible(range)
        }
    }

    private enum Key {
        static let escape: UInt16 = 53
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let space: UInt16 = 49
    }

    override var acceptsFirstResponder: Bool { true }

    // The cursor and its line anchor are drawn only while this view holds the
    // keys, so both ends of that have to repaint — otherwise a cursor stays
    // behind on a transcript nobody is reading any more.
    override func becomeFirstResponder() -> Bool {
        defer { needsDisplay = true }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { needsDisplay = true }
        return super.resignFirstResponder()
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        if handle(event) { return }
        super.keyDown(with: event)
    }

    private func handle(_ event: NSEvent) -> Bool {
        // A modifier means the key belongs to somebody else — ⌘F, ⌘C, and
        // every menu item in the app.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.subtracting(.shift).isEmpty else { return false }

        lastMoveWasKeyboard = true

        switch event.keyCode {
        case Key.escape:
            dropSelection()
            return true
        case Key.returnKey, Key.enter:
            guard selectedRange().length > 0 else { return false }
            onRequestCodingFocus?()
            return true
        case Key.space:
            toggleSelecting()
            return true
        default:
            break
        }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j": perform(.characterBack)
        case "k": perform(.characterForward)
        case "h": perform(.wordBack)
        case "l": perform(.wordForward)
        case "n": perform(.lineUp)
        case "m": perform(.lineDown)
        case "u": perform(.sentenceStart)
        case "i": perform(.sentenceEnd)
        // Yank, near enough: it takes the sentence rather than moving over it.
        case "y": perform(.selectSentence)
        default:
            lastMoveWasKeyboard = false
            return false
        }
        return true
    }

    func perform(_ command: ReaderCommand) {
        // Any motion that is not up or down gives up the column it was aiming
        // for; see `goalColumn`.
        if command != .lineUp, command != .lineDown { goalColumn = nil }

        let text = string as NSString
        switch command {
        case .characterBack: moveCaret(to: TextMotion.characterBefore(caret, in: text))
        case .characterForward: moveCaret(to: TextMotion.characterAfter(caret, in: text))
        case .wordBack: moveCaret(to: TextMotion.wordBefore(caret, in: text))
        case .wordForward: moveCaret(to: TextMotion.wordAfter(caret, in: text))
        case .lineUp: moveCaretByLine(-1)
        case .lineDown: moveCaretByLine(1)
        // Moving, not selecting. Sentence boundaries are the useful places to
        // stand in a transcript, so these are how you get about; selecting one
        // is its own key below.
        case .sentenceStart:
            if let to = SentenceScanner.startFrom(caret, in: text) { moveCaret(to: to) }
        case .sentenceEnd:
            if let to = SentenceScanner.endFrom(caret, in: text) { moveCaret(to: to) }
        case .selectSentence: select(SentenceScanner.current(at: caret, in: text))
        case .toggleSelecting: toggleSelecting()
        }
    }

    /// The spacebar, both ways: start marking from here, or forget it.
    private func toggleSelecting() {
        if anchor == nil {
            anchor = caret
            report()
        } else {
            dropSelection()
        }
    }

    /// Escape, and the second press of the spacebar. The cursor stays exactly
    /// where it was left — only the marking goes.
    func dropSelection() {
        anchor = nil
        setSelectedRange(NSRange(location: caret, length: 0))
        needsDisplay = true
        report()
    }

    // MARK: - Moving

    func moveCaret(to offset: Int) {
        caret = min(max(offset, 0), (string as NSString).length)
        if let anchor {
            setSelectedRange(
                NSRange(location: min(anchor, caret), length: abs(caret - anchor))
            )
        } else {
            setSelectedRange(NSRange(location: caret, length: 0))
        }
        revealCaret(NSRange(location: caret, length: 0))
        needsDisplay = true
        report()
    }

    /// Up and down are the one pair that cannot be worked out from the string:
    /// a line is however much happened to fit, so the question has to go to
    /// the thing that laid it out.
    private func moveCaretByLine(_ direction: Int) {
        guard let geometry = caretGeometry() else { return }

        // The column to aim for, kept across a run of up-and-downs so a short
        // line in the middle of a paragraph does not drag the cursor left and
        // leave it there.
        let column = goalColumn ?? geometry.bar.midX
        goalColumn = column

        // The middle of the line above or below — in the view's coordinates,
        // which is container space plus the inset on *both* axes. Leaving the
        // vertical half of that conversion out is what broke this: eight
        // points is nothing going up, where there is half a line of room to
        // spare, and everything going down, where it puts the point back on
        // the line it started from.
        let target = NSPoint(
            x: column + textContainerInset.width,
            y: geometry.bar.midY + CGFloat(direction) * geometry.lineHeight
                + textContainerInset.height
        )
        let index = characterIndexForInsertion(at: target)
        guard index != NSNotFound else { return }

        // Never the wrong way. A hit test in the padding past either end of the
        // text can answer with an offset behind the cursor, and taking it at
        // face value is how down off the last line came back up at the top.
        // Off the end of the text, the end of the text is the answer.
        let end = (string as NSString).length
        if direction > 0, index <= caret {
            guard caret < end else { return }
            moveCaret(to: end)
        } else if direction < 0, index >= caret {
            guard caret > 0 else { return }
            moveCaret(to: 0)
        } else {
            moveCaret(to: index)
        }
    }

    /// A whole sentence, selected outright, with the cursor left at its end so
    /// the next one is one keypress away.
    private func select(_ range: NSRange?) {
        guard let range else { return }
        anchor = range.location
        caret = NSMaxRange(range)
        setSelectedRange(range)
        revealCaret(range)
        needsDisplay = true
        report()
    }

    private func report() {
        let selection = selectedRange()
        onCaretMove?(caret)
        onSelectionChange?(
            selection.length > 0 ? selection : nil, lastMoveWasKeyboard
        )
    }

    /// Jumped to from the sidebar: select the words and leave the cursor at
    /// the end of them, exactly as if the keys had done it.
    func reveal(_ range: NSRange) {
        anchor = range.location
        caret = NSMaxRange(range)
        lastMoveWasKeyboard = true
        setSelectedRange(range)
        revealCaret(range)
        needsDisplay = true
        report()
    }

    // MARK: - The mouse

    override func mouseDown(with event: NSEvent) {
        lastMoveWasKeyboard = false
        anchor = nil
        super.mouseDown(with: event)
        let selection = selectedRange()
        caret = NSMaxRange(selection)
        if selection.length > 0 { anchor = selection.location }
        needsDisplay = true
        report()
    }

    // MARK: - Drawing the cursor

    /// Steady, not blinking. A bar winking on and off in the middle of a
    /// paragraph you are trying to read is noise, and this one is a place
    /// marker rather than an invitation to type.
    ///
    /// Three passes, in this order for a reason: the line anchor has to go
    /// under the words, `super` draws the words and any selection over it, and
    /// the cursor goes on top of both. Filling the line after `super` would
    /// wash the text it is meant to be pointing at.
    override func draw(_ dirtyRect: NSRect) {
        let geometry = window?.firstResponder === self ? caretGeometry() : nil

        if let geometry {
            ReaderMarks.lineAnchor.setFill()
            // Edge to edge. A band that stops where the words stop draws
            // attention to how long the line happens to be, which is the one
            // thing about it that does not matter.
            var line = offsetIntoView(geometry.line)
            line.origin.x = 0
            line.size.width = bounds.width
            line.fill()
        }

        drawSelectionBands()

        super.draw(dirtyRect)

        // Only where there is no selection: with one, the selection says where
        // you are and a cursor at one end of it says it twice.
        guard let geometry, selectedRange().length == 0 else { return }

        // Armed by the spacebar, before any motion has given it a length.
        //
        // Until now nothing on screen changed when selection mode began — you
        // found out by moving and seeing what happened, which is the wrong way
        // round. Wearing the selection's own colour says it plainly, and says
        // it in the terms the next keystroke will use: this is a selection of
        // one character, and moving will make it longer.
        let selecting = anchor != nil

        if let block = geometry.block, blockCursor || selecting {
            // Translucent, so the letter underneath still reads. A solid block
            // would mean redrawing the glyph inverted, which is a lot of work
            // to make text harder to read.
            (selecting ? ReaderMarks.selection : ReaderMarks.cursor).setFill()
            offsetIntoView(block).fill()
        } else {
            ReaderMarks.cursor.setFill()
            var bar = offsetIntoView(geometry.bar)
            bar.size.width = 2
            if bar.height <= 0 { bar.size.height = geometry.lineHeight }
            bar.fill()
        }
    }

    /// Container space to the view's own, which is the inset on both axes.
    /// The selection, drawn here rather than left to the text view.
    ///
    /// The text view highlights the whole line box, which is taller than the
    /// letters by however much line spacing is set — so on a generously spaced
    /// transcript its bands and the cursor could not agree on a height. Drawing
    /// it here puts the selection, the cursor and the line anchor on one band
    /// by construction instead of by coincidence.
    private func drawSelectionBands() {
        let selected = selectedRange()
        guard selected.length > 0,
              let layoutManager = textLayoutManager,
              let contentStorage = layoutManager.textContentManager as? NSTextContentStorage,
              let range = contentStorage.textRange(forCharacterRange: selected)
        else { return }

        ReaderMarks.selection.setFill()
        layoutManager.enumerateTextSegments(
            in: range, type: .selection, options: []
        ) { _, frame, baseline, _ in
            let band = self.offsetIntoView(frame)
            self.characterBand(
                x: band.minX,
                width: band.width,
                baseline: band.minY + baseline
            ).fill()
            return true
        }
    }

    private func offsetIntoView(_ rect: NSRect) -> NSRect {
        rect.offsetBy(dx: textContainerInset.width, dy: textContainerInset.height)
    }

    /// Everything the cursor needs drawing and moving by, in container space.
    struct CaretGeometry {
        /// The thin bar: where an insertion point would be.
        let bar: NSRect
        /// The character the cursor is standing on, for a block cursor. Nil at
        /// the very end of the document, where there is nothing to stand on.
        let block: NSRect?
        /// The whole line, full width, for the anchor highlight.
        let line: NSRect
        let lineHeight: CGFloat
    }

    /// Where the cursor sits, how tall its line is, and what is under it.
    ///
    /// The height comes from the line fragment rather than from the caret
    /// segment, because a segment for an empty range is reliable about where
    /// the cursor is and not about how tall its line is. A paragraph that
    /// wrapped is one fragment holding several lines, so the right one has to
    /// be picked out of it.
    func caretGeometry() -> CaretGeometry? {
        guard let layoutManager = textLayoutManager,
              let contentStorage = layoutManager.textContentManager as? NSTextContentStorage
        else { return nil }

        let documentStart = contentStorage.documentRange.location
        guard let location = contentStorage.location(documentStart, offsetBy: caret)
        else { return nil }

        // The end of the document has no layout fragment of its own, so its
        // geometry has to be read from the last character instead. Returning
        // nil here is what broke the last line: a motion that cannot find the
        // cursor does nothing at all, so up and down both died down there, and
        // so did the centring.
        let fragment = layoutManager.textLayoutFragment(for: location)
            ?? contentStorage.location(documentStart, offsetBy: max(0, caret - 1))
                .flatMap { layoutManager.textLayoutFragment(for: $0) }
        guard let fragment else { return nil }

        var segment: NSRect?
        layoutManager.enumerateTextSegments(
            in: NSTextRange(location: location), type: .selection, options: []
        ) { _, frame, _, _ in
            segment = frame
            return false
        }

        let top = fragment.layoutFragmentFrame.origin.y
        let lines = fragment.textLineFragments
        let line = lines.first { line in
            guard let segment else { return true }
            let lineTop = top + line.typographicBounds.minY
            return segment.midY >= lineTop
                && segment.midY < lineTop + line.typographicBounds.height
        } ?? lines.first

        let height = max(line?.typographicBounds.height ?? fragment.layoutFragmentFrame.height, 1)
        let lineTop = top + (line?.typographicBounds.minY ?? 0)
        // Where the letters actually sit on this line. `glyphOrigin` is the
        // baseline's offset inside the line box, which is the only thing that
        // locates the letters when the box has been stretched by line spacing.
        let baseline = lineTop + (line?.glyphOrigin.y ?? height * 0.8)
        let bar = segment ?? NSRect(
            x: fragment.layoutFragmentFrame.minX + (line?.typographicBounds.maxX ?? 0),
            y: lineTop,
            width: 1,
            height: height
        )

        // The character being stood on, which is a range of one rather than an
        // empty one — and `.standard` rather than `.selection`, because what is
        // wanted is the glyph's own box.
        var block: NSRect?
        if caret < (string as NSString).length,
           let next = contentStorage.location(documentStart, offsetBy: caret + 1),
           let span = NSTextRange(location: location, end: next) {
            layoutManager.enumerateTextSegments(in: span, type: .standard, options: []) {
                _, frame, _, _ in
                block = frame
                return false
            }
        }
        // The segment is as tall as the line box; the cursor wants to be as
        // tall as the letters. A newline also has no width to speak of, so
        // standing on one would draw a sliver — give it the width of a space.
        if let found = block {
            block = characterBand(
                x: found.minX,
                width: found.width < 2 ? characterHeight * 0.45 : found.width,
                baseline: baseline
            )
        }

        return CaretGeometry(
            bar: bar,
            block: block,
            line: characterBand(
                x: 0,
                width: textContainer?.size.width ?? bounds.width,
                baseline: baseline
            ),
            // The line box, not the letters: motion and the chase think in
            // lines, and a line is how far the page moves.
            lineHeight: height
        )
    }
}

// MARK: - The gutter

/// Coloured bars beside the text, one lane per overlapping code.
///
/// The gutter is how this stays readable when a passage carries four codes.
/// A background colour per code cannot be done at all — they would paint over
/// each other — and a different underline per code turns a transcript into a
/// barcode. Out here each code gets a line of its own, in its own colour, and
/// the text keeps being text.
final class ExcerptRulerView: NSRulerView {
    struct Bar {
        let range: NSRange
        let lane: Int
        let colour: NSColor
    }

    var bars: [Bar] = []

    override var isFlipped: Bool { true }

    /// Only the markers.
    ///
    /// `NSRulerView` draws itself a background and a rule line down its inside
    /// edge, which here read as a second margin beside the text and said
    /// nothing the marks were not already saying. Skipping `super` is what
    /// leaves the marks alone on the page.
    override func draw(_ dirtyRect: NSRect) {
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = clientView as? NSTextView,
              let layoutManager = textView.textLayoutManager,
              let contentStorage = layoutManager.textContentManager as? NSTextContentStorage
        else { return }

        // Only what is on screen. TextKit 2 lays out the viewport and no more,
        // so asking about the rest would either draw nothing or force the
        // whole document to lay out — the one thing this design avoids.
        guard let visible = visibleCharacterRange(layoutManager, contentStorage) else { return }

        let originY = convert(NSPoint.zero, from: textView).y + textView.textContainerInset.height

        for bar in bars where NSIntersectionRange(bar.range, visible).length > 0 {
            guard let textRange = contentStorage.textRange(forCharacterRange: bar.range) else {
                continue
            }
            var top = CGFloat.greatestFiniteMagnitude
            var bottom = -CGFloat.greatestFiniteMagnitude
            layoutManager.enumerateTextSegments(
                in: textRange, type: .standard, options: []
            ) { _, frame, _, _ in
                top = min(top, frame.minY)
                bottom = max(bottom, frame.maxY)
                return true
            }
            guard bottom > top else { continue }

            let lane = min(bar.lane, WhiteboardStyle.codeMaxLanes - 1)
            let x = WhiteboardStyle.codeLaneSpacing
                + CGFloat(lane)
                * (WhiteboardStyle.codeBarWidth + WhiteboardStyle.codeLaneSpacing)
            let barRect = NSRect(
                x: x,
                y: top + originY,
                width: WhiteboardStyle.codeBarWidth,
                height: max(bottom - top, 2)
            )
            guard barRect.intersects(rect) else { continue }
            bar.colour.setFill()
            NSBezierPath(
                roundedRect: barRect,
                xRadius: WhiteboardStyle.codeBarWidth / 2,
                yRadius: WhiteboardStyle.codeBarWidth / 2
            ).fill()
        }
    }

    private func visibleCharacterRange(
        _ layoutManager: NSTextLayoutManager, _ contentStorage: NSTextContentStorage
    ) -> NSRange? {
        guard let viewport = layoutManager.textViewportLayoutController.viewportRange else {
            return nil
        }
        let start = contentStorage.offset(
            from: contentStorage.documentRange.location, to: viewport.location
        )
        let end = contentStorage.offset(
            from: contentStorage.documentRange.location, to: viewport.endLocation
        )
        guard end >= start else { return nil }
        return NSRange(location: start, length: end - start)
    }
}

extension NSTextContentStorage {
    /// A character range as TextKit 2 wants it. The two coordinate systems are
    /// the same places counted differently, and this is the crossing.
    func textRange(forCharacterRange range: NSRange) -> NSTextRange? {
        guard let start = location(documentRange.location, offsetBy: range.location),
              let end = location(start, offsetBy: range.length)
        else { return nil }
        return NSTextRange(location: start, end: end)
    }
}

// MARK: - Importing

enum DocumentImportPanel {
    /// Returns the files the user picked, or nothing if they cancelled.
    @MainActor
    static func run() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = DocumentStore.importableTypes
        panel.message = "Choose one or more transcripts to import"
        panel.prompt = "Import"
        return panel.runModal() == .OK ? panel.urls : []
    }
}
