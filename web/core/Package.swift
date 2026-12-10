// swift-tools-version: 6.0
import PackageDescription

// The app's shared core (ThreeEPlan/Core), compiled to WebAssembly for the web site and the Android app.
// `prepare.sh` copies the core here; nothing in Sources/E3Core/Shared is edited by hand.
let package = Package(
    name: "E3Core",
    targets: [
        .executableTarget(
            name: "E3Core",
            path: "Sources/E3Core",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags([
                    // A library the page calls into, not a program that runs once
                    "-Xclang-linker", "-mexec-model=reactor",
                    "-Xlinker", "--export=e3_alloc",
                    "-Xlinker", "--export=e3_free",
                    "-Xlinker", "--export=e3_call",
                    "-Xlinker", "--export=e3_result",
                    "-Xlinker", "--export=e3_result_length",
                    "-Xlinker", "-z", "-Xlinker", "stack-size=4194304",
                    "-Xlinker", "--strip-debug",
                ])
            ]
        )
    ]
)
