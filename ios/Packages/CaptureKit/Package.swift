// swift-tools-version:5.10
// CaptureKit: the plain-Swift heart of the app. Builds and tests on Linux (`swift test`) and on Apple platforms.
// Nothing here imports UIKit, ARKit, RoomPlan or AVFoundation: device code lives in ios/App and talks to these
// modules through protocols.
import PackageDescription

let package = Package(
    name: "CaptureKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CaptureModels", targets: ["CaptureModels"]),
        .library(name: "CaptureCore", targets: ["CaptureCore"]),
        .library(name: "FloorPlan", targets: ["FloorPlan"]),
        .library(name: "Checklist", targets: ["Checklist"]),
        .library(name: "VisitFlow", targets: ["VisitFlow"]),
        .library(name: "Capture3D", targets: ["Capture3D"]),
    ],
    targets: [
        // Lead-owned: package schema v0.1 types, units, IDs, errors, log events, stand-ins.
        .target(name: "CaptureModels"),
        // Agent A: visit store, crash recovery, package assembly, upload queue, app logs, storage guard.
        .target(name: "CaptureCore", dependencies: ["CaptureModels"]),
        // Agent B: merge room scans into one plan, origin, wall types, scale check.
        .target(name: "FloorPlan", dependencies: ["CaptureModels"]),
        // Agent E: standard lists, plan gen questions, Fable items, review gate.
        .target(name: "Checklist", dependencies: ["CaptureModels"], resources: [.copy("Resources")]),
        // Agent C: screen logic without UI (visit steps, form models, project download state). Linux-tested.
        .target(name: "VisitFlow", dependencies: ["CaptureModels", "CaptureCore", "FloorPlan", "Checklist"]),
        // v2 Agent A: frame maths, PLY, coverage, pose log, capture policy, v2 records. Linux-tested; no ARKit here.
        .target(name: "Capture3D", dependencies: ["CaptureModels", "CaptureCore", "FloorPlan"]),
        .testTarget(name: "CaptureModelsTests", dependencies: ["CaptureModels"]),
        .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore", "Capture3D"]),
        .testTarget(name: "FloorPlanTests", dependencies: ["FloorPlan"]),
        .testTarget(name: "ChecklistTests", dependencies: ["Checklist"]),
        .testTarget(name: "VisitFlowTests", dependencies: ["VisitFlow", "Capture3D"]),
        .testTarget(name: "Capture3DTests", dependencies: ["Capture3D", "CaptureCore", "CaptureModels", "FloorPlan"]),
    ]
)
