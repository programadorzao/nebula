import Foundation
import Combine
import WidgetKit

/// Reloads the disk widget after files are removed on any screen. Call
/// `start()` once; calling it again does nothing.
@MainActor
enum DiskWidgetRefresh {
    private static var subscription: AnyCancellable?

    static func start() {
        guard subscription == nil else { return }
        subscription = NotificationCenter.default.publisher(for: .nebulaFilesRemoved)
            // APFS takes a moment to give the space back, and bulk removals
            // can come in bursts.
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { _ in WidgetCenter.shared.reloadTimelines(ofKind: "nebula.disk") }
    }
}
