import AppKit
import SwiftUI

/// Maps the active tool to the pointer shown over the canvas. Until this existed
/// every tool showed the plain arrow, so nothing told you whether the next drag
/// would draw, pan, or crop.
///
/// The mapping is `nonisolated static` and free of AppKit state so it can be
/// covered by `AppTests` without a window or a permission grant — the same split
/// used by `CalendarGrid` and `WindowTiler`.
enum EditorCursors {
    /// The cursor for `tool`. `panning` is true while a hand-tool drag is in
    /// flight, which is the only state that changes a tool's cursor mid-gesture.
    nonisolated static func cursor(for tool: Tool, panning: Bool = false) -> NSCursor {
        switch tool {
        case .select:
            return .arrow
        case .hand:
            return panning ? .closedHand : .openHand
        case .text:
            return .iBeam
        case .crop, .arrow, .line, .rectangle, .roundedRectangle,
             .ellipse, .highlight, .blur, .freehand, .counter:
            return .crosshair
        }
    }

    /// The cursor for a selection resize handle. Corner handles keep the
    /// crosshair — AppKit ships no public diagonal resize cursor, and the
    /// straight two-way arrows would point the wrong way.
    nonisolated static func cursor(for handle: EditorViewModel.Handle) -> NSCursor {
        switch handle {
        case .start, .end, .topLeft, .topRight, .bottomLeft, .bottomRight:
            return .crosshair
        case .top, .bottom:
            return .resizeUpDown
        case .left, .right:
            return .resizeLeftRight
        }
    }
}

extension View {
    /// Shows `tool`'s cursor while the pointer is over this view, and refreshes
    /// it immediately when the tool or panning state changes while hovered.
    func editorCursor(tool: Tool, panning: Bool) -> some View {
        modifier(EditorCursorModifier(tool: tool, panning: panning))
    }
}

private struct EditorCursorModifier: ViewModifier {
    let tool: Tool
    let panning: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    isHovered = true
                    EditorCursors.cursor(for: tool, panning: panning).set()
                case .ended:
                    isHovered = false
                    NSCursor.arrow.set()
                }
            }
            .onChange(of: tool) { _, newTool in
                if isHovered { EditorCursors.cursor(for: newTool, panning: panning).set() }
            }
            .onChange(of: panning) { _, newPanning in
                if isHovered { EditorCursors.cursor(for: tool, panning: newPanning).set() }
            }
    }
}
