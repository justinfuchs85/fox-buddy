// swift-tools-version:5.9
// The habit den's logic, shared by the iPhone app and its widget: habits, the day-by-day ledger of what you
// did, his four vitals, and how he looks. No UI and no HealthKit here, so it's all unit-tested.
import PackageDescription

let package = Package(
    name: "FoxBuddyKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "FoxBuddyKit", targets: ["FoxBuddyKit"])],
    targets: [
        .target(name: "FoxBuddyKit"),
        .testTarget(name: "FoxBuddyKitTests", dependencies: ["FoxBuddyKit"]),
    ]
)
