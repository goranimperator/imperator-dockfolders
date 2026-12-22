// The same file in Imperator MenuBarFolders and Imperator DockFolders. Change it in one and copy
// it to the other unchanged.
import AppKit
import SwiftUI

/// Brandbook 19: a click outside the field being edited ends the edit, and the field's
/// focus loss saves it. A click on empty space moves no focus in SwiftUI, so without
/// this the field stayed open after a click elsewhere, with the new name unsaved.
/// Put on the field itself: it watches clicks while the field is on screen.
struct ClickAwayEndsEditing: ViewModifier {
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                remove()
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                    // The first responder while typing is the field's own editor.
                    guard let window = event.window, let editor = window.firstResponder as? NSView else { return event }
                    if !editor.convert(editor.bounds, to: nil).contains(event.locationInWindow) {
                        window.makeFirstResponder(nil)
                    }
                    return event
                }
            }
            .onDisappear { remove() }
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

extension View {
    /// See `ClickAwayEndsEditing`.
    func clickAwayEndsEditing() -> some View { modifier(ClickAwayEndsEditing()) }
}
