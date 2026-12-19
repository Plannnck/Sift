#if DEBUG
import AppKit
import SwiftUI
import SiftCore

/// Local layout checks only. All data is synthetic and this is excluded from releases.
@MainActor enum Preview {
    static func render(_ model: Model) {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: ".build/previews")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func save(_ name: String, dark: Bool = false) {
            let view = NSHostingView(rootView: Panel(model: model).environment(\.colorScheme, dark ? .dark : .light))
            view.frame = .init(x: 0, y: 0, width: Panel.width, height: Panel.height)
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name+".png"))
        }
        model.health = HealthSnapshot(cpuUsage: 0.19, memoryUsed: 10_340_000_000, memoryTotal: 17_179_869_184,
                                      diskAvailable: 142_650_000_000, diskTotal: 494_384_678_000, thermalState: .nominal,
                                      uptime: 110_400)
        save("home")
        save("night", dark: true)
        model.page = .health
        save("health")
        model.page = .settings
        save("settings")
        model.page = .review
        model.scan = .safety
        let file = DownloadItem(url: URL(filePath: "/Downloads/sample.pdf.command"),
                                bytes: 32654, reason: "Double extension · ends in .command")
        let app = DownloadItem(url: URL(filePath: "/Downloads/Example.dmg"),
                               bytes: 289225452, reason: "Installer or disk image · confirm the source.")
        model.review = Review(downloads: DownloadReport(items: [file,app], inspected: 22, skipped: 3, engine: "Local checks",
                                                        note: "Top level only. 18 of 22 files checked against 255 fingerprints. ClamAV unavailable."))
        model.selected = [file.id.path]
        save("security")
        model.page = .confirm
        save("confirm")
        model.page = .review
        model.scan = .cleanup
        let base = URL(filePath: "/private/tmp").appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        for folder in ["Google/Chrome/Default/Cache", "Firefox/Profiles/xyz.default/cache2", "BraveSoftware/Brave-Browser/Default/Cache"] {
            let dir = base.appending(path: "Library/Caches/" + folder)
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try! Data(repeating: 0x41, count: 291_456).write(to: dir.appending(path: "file"))
        }
        model.review = Review(storage: try! StorageScanner(home: base).scan())
        model.selected = Set(model.review.items.filter { $0.owners.contains("org.mozilla.firefox") }.map(\.id))
        model.openBundles = ["com.google.Chrome"]
        save("cleanup")
        save("cleanup-dark", dark: true)
        model.page = .receipt
        save("receipt")
    }
}
#endif
