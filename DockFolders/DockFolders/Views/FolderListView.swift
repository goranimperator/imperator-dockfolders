import AppKit
import SwiftUI

/// The sidebar's folder rows, the same as Imperator MenuBarFolders' sidebar: grip,
/// glyph, name and count, then the Dock indicator and the trash.
struct FolderListView: View {
    @Environment(FolderStore.self) private var store
    @Binding var selectedFolder: DockFolder?
    @State private var folderToDelete: DockFolder?
    /// The id of the folder whose name is being edited. An id, not a folder value:
    /// a reload while the field is open would make a stored value stale, and the
    /// field would vanish and commit through it.
    @State private var editingFolderID: String?
    @State private var editedName: String = ""
    @FocusState private var isRenameFieldFocused: Bool

    /// Brandbook 7.18, the house settle, for the VoiceOver moves.
    private static let settle = Animation.spring(response: 0.32, dampingFraction: 0.8)
    /// Where each row sits, so a dropped row glides into its place (`DropLanding`).
    @State private var rowFrames = RowFrames<String>()
    @State private var anchor = ViewAnchor()

    /// Whitespace around a row's fill: at the sidebar edges and between rows.
    private static let gap: CGFloat = 8
    /// Where the row's content sits, matching the rows below the list.
    private static let contentMargin: CGFloat = 20
    /// Vertical padding inside the fill.
    private static let contentPaddingY: CGFloat = 12
    /// Between the parts of a row.
    private static let itemGap: CGFloat = 10
    /// Every glyph in a row, the grip, the folder, the Dock and the trash, is fitted
    /// into one square of the grip's height, so all of them are the same size.
    private static let glyph: CGFloat = DragGrip.height

    var body: some View {
        // Apple's own drag to reorder (brandbook 7.18): `.reorderable()` on the rows and
        // `.reorderContainer(for:)` on the stack. The row you grab lifts, the others slide
        // out of its way, and SwiftUI hands over the move once, on the drop.
        ScrollView {
            VStack(spacing: 0) {
                ForEach(store.folders) { folder in
                    row(folder)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rowFrames.byID[folder.id] = $0 }
                        .accessibilityAction(named: "Move Up") { move(folder, by: -1) }
                        .accessibilityAction(named: "Move Down") { move(folder, by: 1) }
                }
                .reorderable()
            }
            .padding(.vertical, Self.gap / 2)
            .reorderContainer(for: DockFolder.self, isEnabled: store.folders.count > 1 && editingFolderID == nil) { difference in
                var next = store.folders
                difference.apply(to: &next)
                // Also for a drop back into its own place: the row glides there.
                DropLanding.target = rowFrames.landing(of: difference.sources.first, in: next.map(\.id),
                                                       oldOrder: store.folders.map(\.id))
                guard next.map(\.id) != store.folders.map(\.id) else { return }
                store.reorderFolders(to: next)
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering: DropLanding.prepare(); rowFrames.dragEntered()
                case .ended, .dataTransferCompleted: DropLanding.target = nil
                default: break
                }
            }
        }
        // A scroll during a drag moves every place a row can land in (`RowFrames`).
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            rowFrames.scrollOffset = y
        }
        .frame(minWidth: 200)
        .background { WindowReader(anchor: anchor) }
        .onChange(of: isRenameFieldFocused) { _, focused in
            if !focused, let id = editingFolderID {
                commitRename(id)
            }
        }
        .alert("Delete DockFolder?", isPresented: Binding(
            get: { folderToDelete != nil },
            set: { if !$0 { folderToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { folderToDelete = nil }
            Button("Delete", role: .destructive) {
                if let folder = folderToDelete {
                    folderToDelete = nil
                    do {
                        try store.deleteFolder(folder)
                        if selectedFolder?.id == folder.id {
                            selectedFolder = nil
                        }
                    } catch {
                        store.failure = .init("Could not delete the DockFolder", error)
                    }
                }
            }
        } message: {
            if let folder = folderToDelete {
                Text("The DockFolder \"\(folder.name)\" and all shortcuts in it will be deleted. The original apps are not affected.")
            }
        }
    }

    private func row(_ folder: DockFolder) -> some View {
        // The selected row sits on a grey fill (brandbook 7.5), light enough that the
        // row keeps its own colours: the name .primary, the rest .secondary.
        let isSelected = selectedFolder?.id == folder.id
        return HStack(spacing: Self.itemGap) {
            // Brandbook 7.18: the grip is .secondary at all times.
            DragGrip()
                .help("Drag to reorder")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)   // Move Up and Move Down are its VoiceOver path

            glyph("folder")
                .accessibilityHidden(true)

            if editingFolderID == folder.id {
                ZStack(alignment: .leading) {
                    // Keeps the row's height: the click that ends the edit would otherwise
                    // move the rows below it, and miss the button it was on.
                    nameAndCount(folder).hidden()
                    TextField("DockFolder name", text: $editedName)
                        .onSubmit { commitRename(folder.id) }
                        .textFieldStyle(.bordered)
                        .textInputBorderShape(.roundedRectangle)
                        .focused($isRenameFieldFocused)
                        // Focused once the field is in the window (brandbook 19).
                        .onAppear { isRenameFieldFocused = true }
                        // Escape keeps the old name (brandbook 19).
                        .onExitCommand { editingFolderID = nil }
                        .clickAwayEndsEditing()
                }
            } else {
                nameAndCount(folder)
                    .expandTapTarget()
                    .simultaneousGesture(TapGesture(count: 2).onEnded { startRename(folder) })
                    // The tap that selects the row is on all of it, which VoiceOver cannot press.
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selectedFolder = folder }
            }

            Spacer()

            if editingFolderID != folder.id {
                // Brandbook 7.5: the tools are always shown, in the text colour, and
                // nothing in the row changes under the pointer.
                HStack(spacing: Self.itemGap) {
                    // The Dock state and its switch in one: Apple's Dock symbol while the
                    // folder is in the Dock, struck through while it is not.
                    Button(action: { store.toggleDock(for: folder) }) {
                        Image(nsImage: folder.isInDock ? DockGlyph.docked : DockGlyph.notDocked)
                            .renderingMode(.template)
                            .frame(width: Self.glyph, height: Self.glyph)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(PressedButtonStyle())
                    .help(folder.isInDock ? "Remove from Dock" : "Add to Dock")
                    .accessibilityLabel(folder.isInDock ? "Remove \(folder.name) from Dock" : "Add \(folder.name) to Dock")
                    Button(action: { folderToDelete = folder }) {
                        glyph("trash")
                    }
                    .buttonStyle(PressedButtonStyle())
                    .help("Delete")
                    .accessibilityLabel("Delete \(folder.name)")
                }
            }
        }
        // Inner padding, inside the fill. Reaches the 20pt margin the rows below the
        // list use, so the grip lines up with their labels.
        .padding(.horizontal, Self.contentMargin - Self.gap)
        .padding(.vertical, Self.contentPaddingY)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The fill rides on the content. 6pt is the radius brandbook 13 gives rows.
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.primary.opacity(0.05) : Color.clear)
        }
        // Outer padding: the visible whitespace around the fill.
        .padding(.horizontal, Self.gap)
        .padding(.vertical, Self.gap / 2)
        // Hit testing goes last, so the whole padded row selects.
        .expandTapTarget()
        .onTapGesture { selectedFolder = folder }
        .contextMenu {
            Button(folder.isInDock ? "Remove from Dock" : "Add to Dock") {
                store.toggleDock(for: folder)
            }
            Button("Rename") {
                anchor.view?.window?.comeForwardForTyping()
                startRename(folder)
            }
            Divider()
            Button("Delete DockFolder", role: .destructive) {
                folderToDelete = folder
            }
        }
    }

    private func nameAndCount(_ folder: DockFolder) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // Brandbook 7.5: names in a row are 13pt.
            Text(folder.name)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
            // Brandbook 3.2: status and metadata are 11pt regular, under the name.
            Text(folder.appCountText)
                .font(.system(size: 11))
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
    }

    /// An SF Symbol at one point size, centred in the row's glyph square, in the
    /// secondary colour. Set as a font, not scaled to fit: symbols at one point size
    /// share Apple's own size and vertical centre, where a scaled-to-fit wide symbol
    /// (the Dock) sat lower than a tall one (the trash).
    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13))
            .frame(width: Self.glyph, height: Self.glyph)
            .foregroundStyle(.secondary)
    }

    /// Keyboard and VoiceOver path: a row that only a pointer can move is a control
    /// half finished.
    private func move(_ folder: DockFolder, by step: Int) {
        guard let next = store.folders.moving(folder.id, by: step) else { return }
        withAnimation(Self.settle) { store.reorderFolders(to: next) }
    }

    private func startRename(_ folder: DockFolder) {
        // As it is now: the menu holds the folder from when it opened, and a name half typed in
        // the header is saved while it is open, which gives the folder a new id.
        guard let folder = store.folders.first(where: { $0.diskID == folder.diskID }) else { return }
        editedName = folder.name
        editingFolderID = folder.id
    }

    /// Commits through the folder as it is now, looked up by id.
    private func commitRename(_ id: String) {
        let trimmed = editedName.trimmingCharacters(in: .whitespacesAndNewlines)
        editingFolderID = nil
        guard let folder = store.folders.first(where: { $0.id == id }),
              !trimmed.isEmpty, trimmed != folder.name else { return }
        do {
            try store.renameFolder(folder, to: trimmed)
            if selectedFolder?.id == folder.id {
                selectedFolder = store.folders.first { $0.name == trimmed }
            }
        } catch {
            store.failure = .init("Could not rename the DockFolder", error)
        }
    }
}

/// The Dock symbol for a folder's Dock state: Apple's `dock.rectangle`, struck through when
/// the folder is not in the Dock. SF Symbols has no slashed form of it (macOS 27.3), so the
/// slash is drawn as Apple draws `rectangle.slash` over the same frame: one line from top
/// left to bottom right, 4.8 of 64 points wide with round ends, and a clear gap of 3.67
/// points on each side cut out of the frame and the Dock bar. Fitted to Apple's pixels on
/// 2026-12-21 (brandbook 7.21).
enum DockGlyph {
    static let docked = make(slashed: false)
    static let notDocked = make(slashed: true)

    /// `nonisolated`, so the drawing handler is too (brandbook 7.21).
    nonisolated private static func make(slashed: Bool) -> NSImage {
        let pointSize: CGFloat = 13
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return NSImage() }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            guard slashed, let context = NSGraphicsContext.current?.cgContext else { return true }
            // Apple's slash in `rectangle.slash` at 64pt, moved onto this symbol's 90 by 69
            // canvas (`rectangle` and `dock.rectangle` share it) and kept as fractions of it.
            let from = CGPoint(x: rect.minX + rect.width * 0.14711, y: rect.minY + rect.height * 0.95630)
            let to = CGPoint(x: rect.minX + rect.width * 0.84656, y: rect.minY + rect.height * 0.04507)
            let unit = pointSize / 64
            context.setLineCap(.round)
            context.setBlendMode(.clear)
            context.setLineWidth((4.805 + 2 * 3.67) * unit)
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
            context.setBlendMode(.normal)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(4.805 * unit)
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
            return true
        }
        image.isTemplate = true   // takes the colour of the glyphs beside it
        return image
    }
}

/// Tells the sidebar, through the anchor, which window it is in.
private struct WindowReader: NSViewRepresentable {
    let anchor: ViewAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
