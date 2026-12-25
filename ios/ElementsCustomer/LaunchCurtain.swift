import SwiftUI

// Match the homepage's first external visit. The reveal never waits on a
// network request, replays on activation or covers a payment callback.
@MainActor
private enum LaunchState {
    static var shown = false
}

@MainActor
struct LaunchCurtain: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var visible = !LaunchState.shown
    @State private var opened = false
    private let artwork = ["CurtainLeft", "CurtainCenter", "CurtainRight"]

    private var showing: Bool { visible && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(showing)
            .allowsHitTesting(!showing)
            .overlay {
                if showing {
                    GeometryReader { geometry in
                        let size = geometry.size
                        ZStack(alignment: .topLeading) {
                            ForEach(artwork.indices, id: \.self) { index in
                                Image(artwork[index]).resizable().scaledToFill()
                                    .frame(width: size.width * 0.34, height: size.height)
                                    .background(Color(white: 8.0 / 255.0))
                                    .clipped()
                                    .offset(x: CGFloat(index) * size.width / 3,
                                            y: opened ? -size.height : 0)
                                    .animation(.timingCurve(0.42, 0, 1, 1, duration: 0.8)
                                        .delay(0.12 * Double(index)), value: opened)
                            }
                        }
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .clipped()
                    }
                    .ignoresSafeArea()
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("launch.curtain")
                    .accessibilityLabel("Elements")
                }
            }
            .task {
                guard visible && !LaunchState.shown else { visible = false; return }
                LaunchState.shown = true
                defer { visible = false }
                guard !reduceMotion else { return }
                do {
                    try await Task.sleep(for: .milliseconds(650))
                    guard visible else { return }
                    opened = true
                    try await Task.sleep(for: .milliseconds(1100))
                } catch { return }
            }
            .onChange(of: phase) { _, next in if next == .background { visible = false } }
            .onChange(of: reduceMotion) { if reduceMotion { visible = false } }
            .onOpenURL { _ in visible = false }
    }
}
