import SwiftUI

/// The Library's shared glass backing for header controls and floating buttons.
struct LibraryGlassSurface<Surface: InsettableShape>: View {
    let shape: Surface
    var interactive = false

    var body: some View {
        if #available(iOS 26.0, *) {
            if interactive {
                shape.fill(Color.clear)
                    .glassEffect(.regular.interactive(), in: shape)
            } else {
                shape.fill(Color.clear)
                    .glassEffect(.regular, in: shape)
            }
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(Color.white.opacity(0.08)) }
                .overlay { shape.stroke(Color.white.opacity(0.2), lineWidth: 0.5) }
        }
    }
}

struct LibraryGlassButtonStyle<Surface: InsettableShape>: ButtonStyle {
    let shape: Surface

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { LibraryGlassSurface(shape: shape, interactive: true) }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
