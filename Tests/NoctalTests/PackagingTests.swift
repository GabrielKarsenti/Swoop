import AppKit
import Foundation
import XCTest

/// The files that Swoop ships for Noctal.
final class PackagingTests: XCTestCase {
    private static var repoRoot: URL {
        // .../Tests/NoctalTests/PackagingTests.swift -> repo root
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    private var resources: URL { Self.repoRoot.appendingPathComponent("Resources", isDirectory: true) }

    func testInfoPlistNamesAnIconThatResolvesToAnIcnsInResources() throws {
        let data = try Data(contentsOf: resources.appendingPathComponent("Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let name = try XCTUnwrap(plist["CFBundleIconFile"] as? String, "CFBundleIconFile missing")
        XCTAssertFalse(name.isEmpty)
        // Launch Services accepts the name with or without the extension.
        let file = name.hasSuffix(".icns") ? name : name + ".icns"
        let icns = resources.appendingPathComponent(file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: icns.path), "\(icns.path) does not exist")
        let image = try XCTUnwrap(NSImage(contentsOf: icns), "AppKit cannot decode \(icns.path)")
        XCTAssertFalse(image.representations.isEmpty)
    }

    /// What the engine and the windows read from Swoop's resources.
    func testEveryFileNoctalNeedsComesWithSwoop() throws {
        let noctal = resources.appendingPathComponent("Noctal", isDirectory: true)
        let page = try String(contentsOf: noctal.appendingPathComponent("index.html"), encoding: .utf8)
        let shown = page.matches(of: /(?:src|href)="(?:\.\/)?([\w.-]+\.(?:js|css))"/).map { String($0.1) }
        XCTAssertFalse(shown.isEmpty)
        for name in shown + ["backstop.sh", "collector.mjs", "chats.mjs", "report.mjs", "LICENSE"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: noctal.appendingPathComponent(name).path), name)
        }
        XCTAssertTrue(try String(contentsOf: noctal.appendingPathComponent("LICENSE"), encoding: .utf8).contains("Krish Garg"))
    }
}
