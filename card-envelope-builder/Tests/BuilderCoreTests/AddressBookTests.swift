import AppKit
import BuilderCore
import Foundation
import XCTest
@testable import CardEnvelopeBuilder

final class AddressBookTests: XCTestCase {
    func testCreateSearchEditAndDeleteDefaultAcrossReopen() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AddressBookStore(file: folder.appendingPathComponent("Private/AddressBook.json"))
        var book = try store.load()
        let address = try PostalAddress(text: "Alex Example\n100 Sample Lane\nExample City, CA 00000")
        let id = try book.save(address)
        try book.setDefaultReturn(id)
        try store.save(book)

        var reopened = try store.load()
        XCTAssertEqual(reopened.search("sample ALEX").map(\.id), [id])
        XCTAssertTrue(reopened.search("unrelated").isEmpty)
        XCTAssertEqual(BuilderFile.newDocument(store: store).design.sender, address.text)
        XCTAssertTrue(BuilderFile().design.sender.isEmpty)
        XCTAssertThrowsError(try reopened.save(address))

        let updated = try PostalAddress(text: "Alex Example\n101 Sample Lane\nExample City, CA 00000")
        try reopened.save(updated, id: id)
        try store.save(reopened)
        XCTAssertEqual(try store.load().defaultReturnAddress?.address, updated)
        reopened.setNeedsReview(true, for: id)
        try store.save(reopened)
        XCTAssertTrue(BuilderFile.newDocument(store: store).design.sender.isEmpty)
        XCTAssertEqual(try store.load().defaultReturnID, id)
        reopened.delete(id)
        try store.save(reopened)
        XCTAssertNil(try store.load().defaultReturnID)
        XCTAssertTrue(try store.load().records.isEmpty)
    }

    func testFolderMigrationDeduplicatesAndFlagsConflictsWithoutChangingSources() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let nested = folder.appendingPathComponent("Older", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let first = try writeBatch("batch-a.json", in: folder, recipients: [
            ["Avery Sample", "101 Sample Lane", "Example City, CA 00000"],
            ["River Sample", "201 Example Lane", "Example City, CA 00000"]
        ])
        let second = try writeBatch("batch-b.json", in: nested, recipients: [
            [" avery sample ", "101  SAMPLE Lane", "Example City, CA 00000"],
            ["Avery Sample", "102 Sample Lane", "Example City, CA 00000"]
        ])
        try Data("{}".utf8).write(to: folder.appendingPathComponent("settings.json"))
        let inputs = try AddressMigrationInput.read([folder, first.0])
        XCTAssertEqual(inputs.sources, 2)
        XCTAssertEqual(inputs.skipped, 1)
        XCTAssertEqual(inputs.addresses.count, 6)

        var book = AddressBook()
        let summary = try book.merge(inputs, reviewNames: ["River"])
        XCTAssertEqual(summary, AddressMigrationSummary(sources: 2, skipped: 1, added: 4, duplicates: 2, flagged: 3))
        XCTAssertNil(book.defaultReturnAddress)
        XCTAssertEqual(book.search("Avery", onlyReview: true).count, 2)
        XCTAssertEqual(book.search("River", onlyReview: true).count, 1)
        XCTAssertEqual(try Data(contentsOf: first.0), first.1)
        XCTAssertEqual(try Data(contentsOf: second.0), second.1)

        for entry in book.search("Avery") { book.setNeedsReview(false, for: entry.id) }
        let repeated = try book.merge(inputs)
        XCTAssertEqual(repeated.added, 0)
        XCTAssertEqual(repeated.duplicates, 6)
        XCTAssertTrue(book.search("Avery", onlyReview: true).isEmpty)
    }

    func testImportFlagsAnExistingConflictingAddressAndPreservesTheDefaultSelection() throws {
        var book = AddressBook()
        let original = try PostalAddress(lines: ["Alex Example", "100 Sample Lane", "Example City, CA 00000"])
        let alternate = try PostalAddress(lines: ["Alex Example", "102 Sample Lane", "Example City, CA 00000"])
        let defaultID = try book.save(original)
        try book.setDefaultReturn(defaultID)
        let input = AddressMigrationInput(addresses: [alternate], sources: 1, skipped: 0)
        XCTAssertEqual(try book.merge(input).flagged, 2)
        XCTAssertEqual(book.defaultReturnID, defaultID)
        XCTAssertNil(book.defaultReturnAddress)
        book.delete(defaultID)
        let replacement = try XCTUnwrap(book.search("Alex").first)
        book.setNeedsReview(false, for: replacement.id)
        try book.setDefaultReturn(replacement.id)
        XCTAssertEqual(book.defaultReturnAddress?.address, alternate)
    }

    func testCorruptAddressBookIsReportedWithoutLeakingContent() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("AddressBook.json")
        let bytes = Data("Fictional invalid content".utf8)
        try bytes.write(to: file)
        let store = AddressBookStore(file: file)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error.localizedDescription, "The local address book could not be read.")
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testAppIconLoadsInAppKit() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources", isDirectory: true)
        let icon = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent("AppIcon.icns")))
        XCTAssertTrue(icon.isValid)
        XCTAssertTrue(icon.representations.contains { $0.pixelsWide >= 256 })
    }

    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func writeBatch(_ name: String, in folder: URL, recipients: [[String]]) throws -> (URL, Data) {
        let url = folder.appendingPathComponent(name)
        let bytes = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "sender": ["Alex Example", "100 Sample Lane", "Example City, CA 00000"],
            "recipients": recipients
        ])
        try bytes.write(to: url)
        return (url, bytes)
    }
}
