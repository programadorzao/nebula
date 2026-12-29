import Foundation

/// A top-level tool area in the sidebar. Nebula started as a single Mac
/// cleaner; this is the seam for adding sibling tools later (each one its
/// own `ToolGroup`, sitting next to the others) without having to redesign
/// navigation again.
struct ToolGroup: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let channels: [Channel]
}

enum ToolCatalog {
    /// Every channel except Home belongs to exactly one group. Home stays a
    /// standalone top-level item (it's the whole app's overview, not one
    /// tool's). Same names and order as the sections in Início.
    static var groups: [ToolGroup] { [
        ToolGroup(
            id: "space",
            title: L("Liberar espaço"),
            systemImage: "wand.and.sparkles",
            channels: [.junk, .trash, .large, .duplicates, .apps, .lens, .disks]
        ),
        ToolGroup(
            id: "care",
            title: L("Cuidar do Mac"),
            systemImage: "shield",
            channels: [.openApps, .protection, .startup, .tuneUp]
        ),
        ToolGroup(
            id: "power",
            title: L("Energia, telas e som"),
            systemImage: "bolt",
            channels: [.awake, .powerSchedule, .magicLid, .audio]
        ),
        // Add the next tool here, e.g.:
        // ToolGroup(id: "...", title: "...", systemImage: "...", channels: [...]),
    ] }
}
