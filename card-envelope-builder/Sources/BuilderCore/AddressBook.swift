import Foundation

public struct PostalAddress: Codable, Equatable, Sendable {
    public let lines: [String]

    public init(lines: [String]) throws {
        let clean = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard Self.isValid(clean), clean.joined(separator: "\n").utf8.count <= 12_000 else {
            throw AddressBookError("Enter a name and two to four address lines.")
        }
        self.lines = clean
    }

    public init(text: String) throws {
        try self.init(lines: text.split(whereSeparator: \.isNewline)
            .map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    public var name: String { lines.first ?? "" }
    public var text: String { lines.joined(separator: "\n") }
    public var detail: String { lines.dropFirst().joined(separator: ", ") }

    static func isValid(_ lines: [String]) -> Bool {
        (3...5).contains(lines.count) && lines.allSatisfy(isValidLine)
    }

    static func isValidLine(_ line: String) -> Bool {
        !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !line.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !line.contains(where: \.isNewline)
    }

    fileprivate static func key(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    fileprivate var key: [String] { lines.map(Self.key) }
    fileprivate var nameKey: String { Self.key(name) }

    public func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(lines: values.decode([String].self, forKey: .lines))
    }

    private enum CodingKeys: String, CodingKey { case lines }
}

public struct AddressBookError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct SavedAddress: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var address: PostalAddress
    public var needsReview: Bool

    public init(id: UUID = UUID(), address: PostalAddress, needsReview: Bool = false) {
        self.id = id
        self.address = address
        self.needsReview = needsReview
    }
}

public struct AddressMigrationSummary: Equatable, Sendable {
    public let sources: Int
    public let skipped: Int
    public let added: Int
    public let duplicates: Int
    public let flagged: Int

    public init(sources: Int, skipped: Int, added: Int, duplicates: Int, flagged: Int) {
        self.sources = sources
        self.skipped = skipped
        self.added = added
        self.duplicates = duplicates
        self.flagged = flagged
    }
}

public struct AddressBook: Codable, Equatable, Sendable {
    static let maximumRecords = 5_000
    private var schemaVersion = 1
    public private(set) var records: [SavedAddress] = []
    public private(set) var defaultReturnID: UUID?

    public init() {}

    public var defaultReturnAddress: SavedAddress? {
        records.first { $0.id == defaultReturnID && !$0.needsReview }
    }

    public func search(_ query: String, onlyReview: Bool = false) -> [SavedAddress] {
        records.filter { (!onlyReview || $0.needsReview) && $0.address.matches(query) }
            .sorted { $0.address.text.localizedStandardCompare($1.address.text) == .orderedAscending }
    }

    @discardableResult
    public mutating func save(_ address: PostalAddress, id: UUID? = nil) throws -> UUID {
        guard !records.contains(where: { $0.address.key == address.key && $0.id != id }) else {
            throw AddressBookError("That address is already saved.")
        }
        if let id {
            guard let index = records.firstIndex(where: { $0.id == id }) else {
                throw AddressBookError("This address has been removed.")
            }
            records[index].address = address
            return id
        }
        guard records.count < Self.maximumRecords else { throw capacityError }
        let entry = SavedAddress(id: UUID(), address: address, needsReview: false)
        records.append(entry)
        return entry.id
    }

    public mutating func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        if defaultReturnID == id { defaultReturnID = nil }
    }

    public mutating func setDefaultReturn(_ id: UUID?) throws {
        guard id == nil || records.contains(where: { $0.id == id }) else {
            throw AddressBookError("Choose a saved return address.")
        }
        defaultReturnID = id
    }

    public mutating func setNeedsReview(_ needsReview: Bool, for id: UUID) {
        if let index = records.firstIndex(where: { $0.id == id }) {
            records[index].needsReview = needsReview
        }
    }

    public mutating func merge(_ importData: AddressMigrationInput,
                               reviewNames: [String] = []) throws -> AddressMigrationSummary {
        var updated = self
        var keys = Set(records.map { $0.address.key })
        var changedNames = Set<String>()
        let requested = Set(reviewNames.map(PostalAddress.key).filter { !$0.isEmpty })
        var requestedMatches = Set<String>()
        for address in importData.addresses {
            let name = address.nameKey
            if requested.contains(name) || name.split(separator: " ").first.map({ requested.contains(String($0)) }) == true {
                requestedMatches.insert(name)
            }
            if keys.insert(address.key).inserted {
                changedNames.insert(name)
                updated.records.append(SavedAddress(id: UUID(), address: address, needsReview: false))
            }
        }
        try updated.validate()
        let added = updated.records.count - records.count
        let counts = Dictionary(grouping: updated.records, by: { $0.address.nameKey }).mapValues(\.count)
        for index in updated.records.indices {
            let key = updated.records[index].address.nameKey
            if requestedMatches.contains(key) || (changedNames.contains(key) && (counts[key] ?? 0) > 1) {
                updated.records[index].needsReview = true
            }
        }
        self = updated
        return AddressMigrationSummary(sources: importData.sources, skipped: importData.skipped, added: added,
                                       duplicates: importData.addresses.count - added,
                                       flagged: records.filter(\.needsReview).count)
    }

    fileprivate func validate() throws {
        guard records.count <= Self.maximumRecords else { throw capacityError }
        guard schemaVersion == 1, Set(records.map(\.id)).count == records.count,
              Set(records.map { $0.address.key }).count == records.count,
              defaultReturnID == nil || records.contains(where: { $0.id == defaultReturnID }) else {
            throw AddressBookError("The local address book could not be read.")
        }
    }

    private var capacityError: AddressBookError { AddressBookError("The address book can hold up to 5,000 addresses.") }
}

public struct AddressBookStore: Sendable {
    private let file: URL

    public init(file: URL) { self.file = file }

    public static var local: Self {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Self(file: home.appendingPathComponent("Library/Application Support/local.card-envelope-builder/AddressBook.json"))
    }

    public func load() throws -> AddressBook {
        do {
            let bytes = try Data(contentsOf: file)
            let book = try JSONDecoder().decode(AddressBook.self, from: bytes)
            try book.validate()
            return book
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return AddressBook()
        } catch {
            throw AddressBookError("The local address book could not be read.")
        }
    }

    public func save(_ book: AddressBook) throws {
        try book.validate()
        let directory = file.deletingLastPathComponent()
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try JSONEncoder().encode(book).write(to: file, options: .atomic)
        } catch {
            throw AddressBookError("Changes could not be saved to the local address book.")
        }
    }
}

public struct AddressMigrationInput: Sendable {
    public let addresses: [PostalAddress]
    public let sources: Int
    public let skipped: Int

    public init(addresses: [PostalAddress], sources: Int, skipped: Int) {
        self.addresses = addresses
        self.sources = sources
        self.skipped = skipped
    }

    public static func read(_ selections: [URL]) throws -> Self {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var seen = Set<URL>()
        var addresses: [PostalAddress] = []
        var sources = 0
        var skipped = 0

        func readFile(_ url: URL) throws {
            guard seen.insert(url.standardizedFileURL).inserted else { return }
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let batch = try? EnvelopeBatch.load(url) else {
                skipped += 1
                return
            }
            guard addresses.count + batch.recipients.count + 1 <= AddressBook.maximumRecords * 4 else {
                throw AddressBookError("Select fewer batch files at a time.")
            }
            var loaded: [PostalAddress] = []
            for lines in [batch.sender] + batch.recipients {
                guard let address = try? PostalAddress(lines: lines) else {
                    skipped += 1
                    return
                }
                loaded.append(address)
            }
            sources += 1
            addresses.append(contentsOf: loaded)
        }

        for url in selections {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try? url.resourceValues(forKeys: keys)
            if values?.isDirectory == true, values?.isSymbolicLink != true {
                guard let files = manager.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants],
                    errorHandler: { _, _ in skipped += 1; return true }) else {
                    skipped += 1
                    continue
                }
                for case let file as URL in files where file.pathExtension.lowercased() == "json" {
                    try readFile(file)
                }
            } else {
                try readFile(url)
            }
        }
        return Self(addresses: addresses, sources: sources, skipped: skipped)
    }
}
