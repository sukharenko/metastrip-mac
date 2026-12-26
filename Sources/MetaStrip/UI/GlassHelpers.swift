import SwiftUI

extension View {
    /// Applies native Liquid Glass on macOS 26+ with a refined material fallback on macOS 14–15.
    @ViewBuilder
    func adaptiveGlassCard(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
            } else {
                self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            }
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    func adaptiveGlassCapsule() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: .capsule)
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
        }
    }

    @ViewBuilder
    func adaptiveGlassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                if let tint {
                    self.buttonStyle(.glassProminent)
                        .tint(tint)
                        .buttonBorderShape(.capsule)
                } else {
                    self.buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                }
            } else {
                self.buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
            }
        } else {
            if prominent {
                if let tint {
                    self.buttonStyle(.borderedProminent)
                        .tint(tint)
                        .controlSize(.regular)
                } else {
                    self.buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                }
            } else {
                self.buttonStyle(.bordered)
                    .controlSize(.regular)
            }
        }
    }

    /// Anchors a bottom action bar using native `.safeAreaBar(.bottom)` on macOS 26+
    /// and `.safeAreaInset(edge: .bottom)` on macOS 14–15.
    @ViewBuilder
    func adaptiveBottomBar<BarContent: View>(@ViewBuilder content: () -> BarContent) -> some View {
        if #available(macOS 26, *) {
            self.safeAreaBar(edge: .bottom) {
                content()
            }
        } else {
            self.safeAreaInset(edge: .bottom, spacing: 0) {
                content()
                    .background(.bar)
            }
        }
    }
}

struct AdaptiveGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}
