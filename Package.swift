// swift-tools-version:5.9
import PackageDescription

// CutCut（原名拉片2，内部名字没改）：LapianCore 是不带界面的地基（工程格式、指纹、同步），
// Lapian2 是应用本身，selftest 是地基的自测程序。
let package = Package(
    name: "Lapian2",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LapianCore"),
        .executableTarget(name: "Lapian2", dependencies: ["LapianCore"]),
        .executableTarget(name: "selftest", dependencies: ["LapianCore"]),
    ]
)
