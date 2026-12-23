import RavanCore
import SwiftUI

struct HeadsImage: View {
    let name: String

    var body: some View {
        if let image = Bundle.main.image(forResource: name) {
            Image(nsImage: image).resizable().interpolation(.high).accessibilityHidden(true)
        }
    }
}

struct AboutView: View {
    @ObservedObject var model: DrawerModel

    var body: some View {
        VStack(spacing: 12) {
            HeadsImage(name: "heads-\(min(model.waiting.count, 10))")
                .frame(width: 320, height: 320)
                .id(model.waiting.count)
                .transition(.opacity)
            Text("Ravan").font(.largeTitle.bold())
            if let version = Version.installed { Text("Version \(version.description)").font(.callout).foregroundStyle(.secondary) }
            Text(model.waitingSummary).foregroundStyle(.secondary)
        }
        .animation(.easeOut(duration: 0.35), value: model.waiting.count)
        .padding(28)
        .frame(width: 400)
    }
}
