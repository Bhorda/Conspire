//
//  ContentView.swift
//  Conspire
//
//  Created by Benjamin Searle on 13/04/2026.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        WhiteboardRootView()
            // Right to the window's edges.
            //
            // The title bar is already hidden, but a hidden title bar still
            // leaves a safe area where it would have been, and content that
            // respects it sits under a band of bare window that belongs to
            // nothing. The sidebar and the reader's bar both already start
            // below `chromeTopInset`, which is what keeps them clear of the
            // traffic lights, so there is nothing up there to protect.
            .ignoresSafeArea()
    }
}

#Preview {
    ContentView()
}
