//
//  CodingBar.swift
//  Conspire
//

import SwiftUI

/// What you code with: select text, type, press Return.
///
/// A panel floating at the foot of the reader rather than a popover pinned to
/// the selection. A popover has to be positioned, which means measuring the
/// selection and fighting the scroll view for where it ended up, and it covers
/// the words you just chose at the moment you are deciding what to call them.
/// This is always in the same place, which is what makes it quick to use
/// twice, and it is glass because it is a control floating over content —
/// the same rule every other floating thing in the app follows.
///
/// It does not quote the words back at you. They are selected on the page
/// directly above it, and a panel that spends its first line repeating what is
/// already in front of you is a panel you read past.
///
/// **Return applies exactly what is typed.** It used to apply the closest
/// match instead, which meant typing "fri" and pressing Return quietly filed
/// the excerpt under "fries" — the one thing a coding tool must never do,
/// because the distinction you are drawing is the work. A suggestion is taken
/// only by cycling to it with Tab, which puts its name in the field where you
/// can see what you are about to agree to.
///
/// It stays open after applying a code, because one span taking several codes
/// is the normal case and not an afterthought.
struct CodingBar: View {
    @ObservedObject var documents: DocumentStore

    /// What the field says. Either what was typed, or the name of whichever
    /// suggestion Tab has reached.
    @State private var term: String = ""
    /// What was actually typed, kept so that cycling past the end of the
    /// suggestions gives it back rather than stranding you on someone else's
    /// word.
    @State private var typed: String = ""
    /// Which suggestion Tab is on, or nil for "what I typed". Nil by default,
    /// and nothing is ever selected for you.
    @State private var highlighted: Int?
    @State private var focusTask: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool

    /// Matched on what was typed rather than on what the field currently says,
    /// so walking through them with Tab does not rewrite the list underfoot.
    private var suggestions: [CodeEntry] {
        Array(documents.suggestions(matching: typed).prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selection = documents.selection {
                appliedChips(selection)
                field
                suggestionRow(selection)
                hint
            } else if let caret = documents.caret, !documents.excerptsAt(caret).isEmpty {
                atPointRow(caret)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, WhiteboardStyle.panelPadding)
        .padding(.vertical, 12)
        .glassPanel(cornerRadius: WhiteboardStyle.inspectorCornerRadius)
        // Two ways in, and the difference matters.
        //
        // With the mouse, the field takes focus on its own — a drag reports a
        // new selection on every mouse move, so this waits for it to settle
        // rather than snatching the field out from under the drag making it.
        //
        // With the keys it does not, ever: the whole point of selecting with
        // the spacebar and a motion is that the keys keep meaning motion. The
        // field is asked for with Return, which arrives as a token below.
        .onChange(of: documents.selection) { _, selection in
            focusTask?.cancel()
            guard selection != nil else {
                reset()
                return
            }
            // A selection is a louder question than a click was.
            documents.caret = nil
            guard !documents.selectionFromKeyboard else { return }
            focusTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                fieldFocused = true
            }
        }
        .onChange(of: documents.codingFocusToken) { _, _ in
            focusTask?.cancel()
            fieldFocused = true
        }
    }

    // MARK: - The field

    private var field: some View {
        TextField("Code this…", text: $term)
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .focused($fieldFocused)
            .onSubmit { applyWhatIsTyped() }
            .onExitCommand { handBackToReader() }
            // Tab belongs to the suggestions here, not to moving focus out of
            // a field that is the only thing anybody wants focused.
            .onKeyPress(phases: .down) { press in
                guard press.key == .tab else { return .ignored }
                cycle(press.modifiers.contains(.shift) ? -1 : 1)
                return .handled
            }
            .onChange(of: term) { _, now in
                // Anything the field says that Tab did not put there is typing,
                // and typing starts the search again from nothing selected.
                if let highlighted, suggestions.indices.contains(highlighted),
                   suggestions[highlighted].text == now {
                    return
                }
                typed = now
                highlighted = nil
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .insetControl(minimumRadius: 8, fill: 0.08)
    }

    private var hint: some View {
        Text(hintText)
            .font(.system(size: 12))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
    }

    private var hintText: String {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Type a code · ⇥ cycles the codebook · esc back to the text"
        }
        if documents.existingCode(named: trimmed) != nil {
            return "⏎ applies “\(trimmed)” · ⇥ cycles"
        }
        return "⏎ makes “\(trimmed)” · ⇥ cycles"
    }

    // MARK: - Rows

    /// What is on the words that were clicked. No field: there is no span to
    /// code, only something already coded to look at or take off.
    private func atPointRow(_ caret: Int) -> some View {
        let here = documents.excerptsAt(caret)
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: "hand.tap")
                .font(.system(size: 12.5))
                .foregroundStyle(.tertiary)
            Text("Coded as")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            ForEach(here) { excerpt in
                chip(for: excerpt)
            }
            Spacer(minLength: 0)
            Button {
                documents.caret = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .frame(height: 26)
    }

    /// What is already on this span, and the only place to take it off again.
    @ViewBuilder
    private func appliedChips(_ selection: NSRange) -> some View {
        let applied = documents.excerptsCovering(selection)
        if !applied.isEmpty {
            HStack(spacing: 5) {
                ForEach(applied) { excerpt in
                    chip(for: excerpt)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func chip(for excerpt: Excerpt) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(colour(of: excerpt.textResourceID))
                .frame(width: 7, height: 7)
            Text(name(of: excerpt.textResourceID))
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
            Button {
                documents.removeExcerpt(excerpt.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Take this code off this excerpt")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .insetControl(minimumRadius: 8, fill: 0.08)
    }

    @ViewBuilder
    private func suggestionRow(_ selection: NSRange) -> some View {
        if !suggestions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, code in
                        Button {
                            documents.apply(codeID: code.id, to: selection)
                            reset()
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(WhiteboardStyle.codeColour(code.colourIndex))
                                    .frame(width: 7, height: 7)
                                Text(code.text)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                if code.excerptCount > 0 {
                                    Text("\(code.excerptCount)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Lit only where Tab has actually been. Nothing is
                        // picked out until you pick it.
                        .insetControl(minimumRadius: 8, fill: highlighted == index ? 0.18 : 0.06)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(height: 32)
        }
    }

    // MARK: - Doing it

    /// Return: the words in the field, exactly as they stand. An existing code
    /// of the same name whatever its capitals is reused rather than doubled —
    /// `createCode` is the one place that decides that, so "Fatigue" and
    /// "fatigue" cannot become two codes by accident.
    private func applyWhatIsTyped() {
        guard let selection = documents.selection else { return }
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        documents.createCode(named: trimmed, applyingTo: selection)
        reset()
    }

    /// Tab and shift-Tab. Walking off either end comes back to what was typed,
    /// so the list is a loop through the codebook and back to your own word.
    private func cycle(_ step: Int) {
        let list = suggestions
        guard !list.isEmpty else { return }

        let next = Self.cycled(from: highlighted, by: step, count: list.count)
        highlighted = next
        term = next.map { list[$0].text } ?? typed
    }

    /// Where Tab goes next. Nil is "what I typed", and it sits at both ends of
    /// the list rather than at one, so the loop always passes back through
    /// your own word instead of wrapping straight from the last suggestion to
    /// the first.
    static func cycled(from current: Int?, by step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return step > 0 ? 0 : count - 1 }
        let moved = current + step
        return (0..<count).contains(moved) ? moved : nil
    }

    private func reset() {
        term = ""
        typed = ""
        highlighted = nil
    }

    /// Escape in the field gives the keys back to the text and leaves
    /// everything else alone: the selection stands, the cursor is where it was
    /// left, and a second Escape — which the reader gets, not this — is what
    /// drops the selection. Two presses, two separate things undone, in the
    /// order they were done.
    private func handBackToReader() {
        reset()
        fieldFocused = false
        documents.focusReader()
    }

    // MARK: - Reading the codebook

    private func name(of codeID: UUID) -> String {
        documents.code(withID: codeID)?.text ?? "—"
    }

    private func colour(of codeID: UUID) -> Color {
        WhiteboardStyle.codeColour(documents.code(withID: codeID)?.colourIndex ?? 0)
    }

    /// The selected words, trimmed the same way the excerpt will be, so the
    /// bar shows what is about to be stored rather than what was dragged over.
    static func snippet(of range: NSRange, in text: String, limit: Int = 90) -> String {
        guard let tight = DocumentText.tightened(range, in: text) else { return "" }
        let quoted = (text as NSString).substring(with: tight)
            .replacingOccurrences(of: "\n", with: " ")
        guard quoted.count > limit else { return quoted }
        return quoted.prefix(limit).trimmingCharacters(in: .whitespaces) + "…"
    }
}
