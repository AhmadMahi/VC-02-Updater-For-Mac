import AppKit
import SwiftUI

/// Frosted panel with a light edge.
private struct GlassCard: ViewModifier {
    let highlighted: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .padding(16)
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay {
                shape.strokeBorder(
                    highlighted
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(LinearGradient(
                            colors: [.white.opacity(0.5), .white.opacity(0.08)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)),
                    lineWidth: highlighted ? 2 : 1)
            }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }
}

extension View {
    func glassCard(highlighted: Bool = false) -> some View {
        modifier(GlassCard(highlighted: highlighted))
    }
}

/// Blurs the desktop behind the window and adds soft color for the panels to pick up.
struct Backdrop: View {
    var body: some View {
        ZStack {
            WindowBlur()
            Circle().fill(Color.teal.opacity(0.45))
                .frame(width: 320, height: 320).blur(radius: 80).offset(x: -150, y: -190)
            Circle().fill(Color.blue.opacity(0.35))
                .frame(width: 340, height: 340).blur(radius: 90).offset(x: 160, y: 180)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct WindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
