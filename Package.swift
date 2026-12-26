// swift-tools-version: 6.2
import PackageDescription

// Built by ./build.sh, which also fetches vendor/FluidAudio (the free on-device voice).
let checks = Context.environment["CHECKS"] != nil
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)] + (checks ? [.define("CHECKS")] : [])
func app(_ name: String) -> Target {
    .executableTarget(name: name, dependencies: ["VoiceCore"], exclude: checks ? [] : ["checks.swift"], swiftSettings: settings)
}

let package = Package(
    name: "Readout", platforms: [.macOS("26.0")],
    dependencies: [.package(path: "vendor/FluidAudio", traits: ["TTS", "NemoTextProcessing"])],
    targets: [
        .target(name: "VoiceCore", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")], swiftSettings: settings),
        app("Readout"), app("DiveRadio"),
    ])
