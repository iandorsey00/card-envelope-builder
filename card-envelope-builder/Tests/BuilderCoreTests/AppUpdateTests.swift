import Foundation
import XCTest
@testable import CardEnvelopeBuilder

final class AppUpdateTests: XCTestCase {
    func testVersionsCompareNumericallyAndAcceptPreviousTwoComponentVersion() throws {
        let old = try XCTUnwrap(AppVersion("0.5"))
        let candidate = try XCTUnwrap(AppVersion("0.8.0"))
        XCTAssertLessThan(old, candidate)
        XCTAssertLessThan(candidate, try XCTUnwrap(AppVersion("0.10.0")))
        XCTAssertEqual(candidate, AppVersion("0.8"))
        XCTAssertNil(AppVersion("0.8.0-rc.1"))
    }

    func testOfficialStableAssetRequired() throws {
        let root = "https://github.com/iandorsey00/card-envelope-builder/releases/download/v0.8.0/"
        let name = "Card-Envelope-Builder-0.8.0-macOS.zip"
        let asset: [String: Any] = ["name": name, "state": "uploaded", "size": 4096,
                                    "browser_download_url": root + name, "digest": "sha256:" + String(repeating: "0", count: 64)]
        let good = try release(asset)
        XCTAssertEqual(try good.archive().size, 4096)
        XCTAssertThrowsError(try release(asset, prerelease: true).archive())
        var modified = asset
        modified["browser_download_url"] = "https://example.invalid/" + name
        XCTAssertThrowsError(try release(modified).archive())
        modified["browser_download_url"] = root + name
        modified["digest"] = nil
        XCTAssertThrowsError(try release(modified).archive())
    }

    private func release(_ asset: [String: Any], prerelease: Bool = false) throws -> AppRelease {
        let json = try JSONSerialization.data(withJSONObject: [
            "tag_name": "v0.8.0", "prerelease": prerelease, "draft": false, "body": "Fictional notes", "assets": [asset]
        ])
        return try JSONDecoder().decode(AppRelease.self, from: json)
    }
}
