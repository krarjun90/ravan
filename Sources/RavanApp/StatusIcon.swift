import AppKit

enum StatusIcon {
    static let positionName = "ravan"
    private static let height: CGFloat = 22

    static func startNearTheClock() {
        let key = "NSStatusItem Preferred Position \(positionName)"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(250, forKey: key) }
    }

    static func image(waiting count: Int) -> NSImage? {
        let image = Bundle.main.image(forResource: "tray-\(min(count, 3))")
        if let image, let pixels = image.representations.first {
            image.size = NSSize(width: height * CGFloat(pixels.pixelsWide) / CGFloat(pixels.pixelsHigh), height: height)
        }
        return image
    }
}
