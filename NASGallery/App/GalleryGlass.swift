import SwiftUI
import UIKit

extension View {
  func galleryGlass() -> some View { modifier(GalleryGlassSurface()) }
}
private struct GalleryGlassSurface: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) var solid
  @Environment(\.colorSchemeContrast) var contrast
  @ViewBuilder func body(content: Content) -> some View {
    if solid || contrast == .increased {
      content.background(Color(uiColor: .secondarySystemBackground), in: Capsule())
        .overlay(Capsule().stroke(.primary.opacity(0.35), lineWidth: 1))
    } else if #available(iOS 26.0, *) {
      content.glassEffect(.regular.interactive(), in: Capsule())
    } else {
      content.background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 0.7))
    }
  }
}