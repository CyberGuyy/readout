// swift-tools-version: 6.2
import PackageDescription

// Built by ./build.sh, which also fetches vendor/FluidAudio (the free on-device voice).
let testing = Context.environment["READOUT_TESTS"] != nil
let package = Package(
    name: "Readout", platforms: [.macOS("26.0")],
    dependencies: [.package(path: "vendor/FluidAudio", traits: ["TTS", "NemoTextProcessing"])],
    targets: [.executableTarget(
        name: "Readout", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], path: "Sources",
        exclude: testing ? [] : ["tests.swift"],
        swiftSettings: [.swiftLanguageMode(.v5)] + (testing ? [.define("TESTS")] : []))])
