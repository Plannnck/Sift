import AppKit
import Observation
import ServiceManagement
import SiftCore

enum Scan: String, Sendable {
    case cleanup = "Cleanup review"
    case browser = "Browser caches"
    case storage = "Storage cleanup"
    case large = "Large downloads"
    case safety = "Download safety"

    var usesDownloads: Bool { self == .safety || self == .large }
    var detail: String {
        switch self {
        case .cleanup: "Checking old caches, logs and browser files."
        case .storage: "Checking app caches and logs over 30 days old."
        case .browser: "Scanning browser cache folders across profiles."
        case .large: "Looking for downloads of 100 MB or more."
        case .safety: "Reviewing files in Downloads on this Mac."
        }
    }

    func perform() throws -> Review {
        switch self {
        case .large:
            return Review(downloads: try DownloadScanner().largeFiles())
        case .safety:
            return Review(downloads: try DownloadScanner().scan())
        default:
            return Review(storage: try StorageScanner().scan(includingBrowsers: self != .storage,
                                                            includingStorage: self != .browser))
        }
    }
}

struct Review: Sendable {
    var storage = StorageReport()
    var downloads: DownloadReport?
    var items: [Candidate] {
        if let downloads { return downloads.items.map(Candidate.download) }
        return storage.groups.flatMap { group in group.items.map { .storage(group, $0) } }
    }
}

enum Page: Equatable {
    case home, settings, health, review, confirm, receipt
}

@MainActor
@Observable
final class Model {
    var page: Page = .home
    var scan: Scan = .cleanup
    var health: HealthSnapshot?
    var refreshing = false
    var scanning = false
    var moving = false
    var issue: String?
    var review = Review()
    var selected = Set<String>()
    var openBundles = Set<String>()
    var openURLs = Set<String>()
    var receipt = TrashReceipt()
    var login = SMAppService.mainApp.status
    var loginError: String?
    var updatingLogin = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var sampler: Task<Void, Never>?

    var title: String {
        switch page {
        case .home: "Sift"
        case .settings: "Settings"
        case .health: "Mac health"
        case .review: scan.rawValue
        case .confirm: "Confirm cleanup"
        case .receipt: "Cleanup summary"
        }
    }

    var chosen: [Candidate] { review.items.filter { selected.contains($0.id) } }
    var busy: Bool { moving || updatingLogin }

    func visible(_ show: Bool) {
        sampler?.cancel()
        sampler = nil
        if !show { return }
        login = SMAppService.mainApp.status
        updateRunning()
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                let values = await HealthMonitor.sample()
                guard !Task.isCancelled else { return }
                self?.health = values
                self?.updateRunning()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func updateRunning() {
        let apps = NSWorkspace.shared.runningApplications
        openBundles = Set(apps.compactMap(\.bundleIdentifier))
        openURLs = Set(apps.compactMap { $0.bundleURL?.path })
        if page == .review || (page == .confirm && !moving) {
            for item in chosen where isOpen(item) { selected.remove(item.id) }
            if page == .confirm && selected.isEmpty { page = .review }
        }
    }

    func isOpen(_ item: Candidate) -> Bool {
        !openBundles.isDisjoint(with: item.owners) || openURLs.contains(item.id)
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            health = await HealthMonitor.sample()
            refreshing = false
        }
    }

    func home() {
        guard !busy else { return }
        task?.cancel()
        task = nil
        scanning = false
        page = .home
        issue = nil
        selected.removeAll()
        review = Review()
        receipt = TrashReceipt()
    }

    func start(_ kind: Scan) {
        guard !busy else { return }
        home()
        scan = kind
        page = .review
        scanning = true
        task = Task {
            let worker = Task.detached(priority: .userInitiated) { try kind.perform() }
            do {
                let result = try await withTaskCancellationHandler(operation: {
                    try await worker.value
                }, onCancel: { worker.cancel() })
                guard !Task.isCancelled else { return }
                review = result
                updateRunning()
            } catch {
                guard !Task.isCancelled else { return }
                issue = kind.usesDownloads
                  ? "Sift couldn’t read Downloads. Check Files & Folders in System Settings → Privacy & Security, then try again."
                  : "Sift couldn’t access the cache folders. \(error.localizedDescription)"
            }
            scanning = false
        }
    }

    func moveToTrash() {
        guard page == .confirm, !busy, !scanning, !chosen.isEmpty else { return }
        let plan = chosen
        moving = true
        task = Task {
            receipt = await TrashService().perform(plan) { item in
                await MainActor.run {
                    NSWorkspace.shared.runningApplications.contains { app in
                        app.bundleURL?.path == item.id || item.owners.contains(app.bundleIdentifier ?? "")
                    }
                }
            }
            moving = false
            selected.removeAll()
            review = Review()
            page = .receipt
            refresh()
        }
    }

    func setLogin(_ enabled: Bool) {
        guard !busy else { return }
        updatingLogin = true
        loginError = nil
        Task {
            defer {
                login = SMAppService.mainApp.status
                updatingLogin = false
            }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch {
                loginError = "macOS couldn’t change this setting. \(error.localizedDescription)"
            }
        }
    }
}
