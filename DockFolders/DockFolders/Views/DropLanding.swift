import AppKit
import ObjectiveC

/// Lands a dropped item in its place, instead of leaving it where the pointer let go
/// (brandbook 7.18).
///
/// Measured on macOS 27.3: on a drop, SwiftUI's reorder asks AppKit to animate the
/// drag image to its destination (`animatesToDestination` is already true) but leaves
/// the image's frame where the pointer let go. For the 0.3 s of that animation the
/// image stands still over an empty place, and then the item appears in its place with
/// a jump. Given the place's frame instead, AppKit glides the image there in the same
/// 0.3 s.
///
/// SwiftUI takes the drop in a private view of its own, which no public API reaches,
/// so its `performDragOperation(_:)` is wrapped at runtime. SwiftUI's own runs first
/// and calls the reorder's move, which sets `target`; then the image gets the place's
/// frame. If a later macOS renames the view, nothing is wrapped and a drop lands as
/// it did before, with the jump.
@MainActor
enum DropLanding {
    /// The centre of the place the dropped item moves to, in SwiftUI's global space. On
    /// macOS that is the window's, from its top left corner with the title bar included,
    /// not the hosting view's (measured: a row 12 points down in a titled window read 44).
    /// The reorder's move sets it during the drop, and the drop uses it once.
    static var target: CGPoint?
    private static var wrapped: Set<ObjectIdentifier> = []

    /// Wraps the drop of SwiftUI's drop views in the app's windows, once per class. Call
    /// it when a drag enters a reorder container, before the drop.
    static func prepare() {
        for window in NSApp.windows {
            guard let root = window.contentView else { continue }
            for view in dropViews(in: root) {
                wrap(type(of: view))
            }
        }
    }

    private static func dropViews(in view: NSView) -> [NSView] {
        var found: [NSView] = []
        if !view.registeredDraggedTypes.isEmpty,
           String(describing: type(of: view)).contains("DraggingDestination") {
            found.append(view)
        }
        for subview in view.subviews {
            found += dropViews(in: subview)
        }
        return found
    }

    private static func wrap(_ viewClass: AnyClass) {
        let selector = #selector(NSDraggingDestination.performDragOperation(_:))
        guard !wrapped.contains(ObjectIdentifier(viewClass)),
              let method = class_getInstanceMethod(viewClass, selector) else { return }
        wrapped.insert(ObjectIdentifier(viewClass))
        typealias Perform = @convention(c) (AnyObject, Selector, NSDraggingInfo) -> Bool
        let original = unsafeBitCast(method_getImplementation(method), to: Perform.self)
        let wrapper: @convention(block) (AnyObject, NSDraggingInfo) -> Bool = { view, info in
            let accepted = original(view, selector, info)
            MainActor.assumeIsolated {
                land(info, in: view as? NSView, accepted: accepted)
            }
            return accepted
        }
        class_replaceMethod(viewClass, selector, imp_implementationWithBlock(wrapper), method_getTypeEncoding(method))
    }

    private static func land(_ info: NSDraggingInfo, in view: NSView?, accepted: Bool) {
        defer { target = nil }
        guard accepted, info.animatesToDestination, let view, let target,
              let window = view.window else { return }
        let center = view.convert(NSPoint(x: target.x, y: window.frame.height - target.y), from: nil)
        // A place scrolled out of sight is left alone: the image would glide off.
        guard view.visibleRect.contains(center) else { return }
        info.enumerateDraggingItems(options: [], for: view, classes: [NSPasteboardItem.self],
                                    searchOptions: [:]) { item, _, _ in
            var frame = item.draggingFrame
            frame.origin = NSPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2)
            item.draggingFrame = frame
        }
    }
}

/// Where each row of a reorderable list sits, by id, so `DropLanding` can find the place
/// a dropped row moves to. A class, so recording a frame redraws nothing.
@MainActor
final class RowFrames<ID: Hashable> {
    /// Each row's frame in SwiftUI's global space, kept current by `onGeometryChange`.
    var byID: [ID: CGRect] = [:]
    /// The frames when the drag came in. While it is held the other rows slide out of
    /// its way and the dragged row's own frame stays where it was (measured), so the
    /// places to land in are the ones from before.
    private var whenDragCame: [ID: CGRect] = [:]
    /// How far a scrolling list has scrolled, kept current by `onScrollGeometryChange`.
    /// Rows that do not scroll leave it at 0.
    var scrollOffset: CGFloat = 0
    private var scrollWhenDragCame: CGFloat = 0

    /// Call when a drag enters the list, before any row has moved.
    func dragEntered() {
        whenDragCame = byID
        scrollWhenDragCame = scrollOffset
    }

    /// Where a dropped row lands in a list of rows of one height: the centre of the place
    /// of the row that stood at its new index when the drag came in, moved by as far as
    /// the list scrolled during the drag.
    func landing(of moved: ID?, in newOrder: [ID], oldOrder: [ID]) -> CGPoint? {
        guard let moved, let index = newOrder.firstIndex(of: moved), index < oldOrder.count,
              let frame = whenDragCame[oldOrder[index]] else { return nil }
        return CGPoint(x: frame.midX, y: frame.midY - (scrollOffset - scrollWhenDragCame))
    }
}
