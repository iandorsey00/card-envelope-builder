import CryptoKit
import Foundation

public struct NativeResult {
    public let status: Int32
    public let output: Data
    public init(status: Int32, output: Data) { self.status = status; self.output = output }
}

public typealias NativeRunner = (String, [String]) throws -> NativeResult

public func runNative(_ executable: String, _ arguments: [String]) throws -> NativeResult {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C"]) { _, locale in locale }
    process.standardOutput = output
    process.standardError = FileHandle.standardError
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return NativeResult(status: process.terminationStatus, output: data)
}

public struct CUPSQueue {
    public let name: String
    public init(_ name: String) throws {
        guard name.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil else {
            throw PrintingError("Expected a local CUPS queue name.")
        }
        self.name = name
    }

    public var uri: String { "ipp://localhost:631/printers/\(name)" }
    fileprivate var socketURI: String { "ipp://%2Fvar%2Frun%2Fcupsd/printers/\(name)" }

    fileprivate func ippCommand(timeout: Int, ticket: URL, pdf: URL? = nil) -> [String] {
        var options = ["/usr/bin/ipptool", "-L", "-X", "-T", String(timeout), "-d", "queue_uri=\(uri)"]
        if let pdf { options += ["-f", pdf.path] }
        return options + [socketURI, ticket.path]
    }
}

public enum JobOperation: String {
    case validate = "Validate-Job"
    case print = "Print-Job"
}

public enum PrintStyle: Equatable {
    case automatic
    case highQualityMonochrome
}

public struct IPPJob {
    public let queue: CUPSQueue
    public let profile: PrintProfile
    public let pdf: URL
    public let style: PrintStyle

    public init(queue: CUPSQueue, profile: PrintProfile, pdf: URL, style: PrintStyle = .automatic) throws {
        try profile.validate()
        self.queue = queue; self.profile = profile; self.pdf = pdf
        self.style = style
    }

    public func ticket(_ operation: JobOperation) -> String {
        let size = profile.paper.sizeIPP
        let margin = profile.marginHundredthsMM
        let document = operation == .print ? "\n FILE $filename" : ""
        let quality = style == .highQualityMonochrome ? "\n ATTR enum print-quality 5\n ATTR keyword print-color-mode monochrome" : ""
        return """
        {
         NAME "ET-8550 \(operation.rawValue)"
         OPERATION \(operation.rawValue)
         VERSION 2.0
         GROUP operation-attributes-tag
         ATTR charset attributes-charset utf-8
         ATTR naturalLanguage attributes-natural-language en
         ATTR uri printer-uri $queue_uri
         ATTR name requesting-user-name $user
         ATTR boolean ipp-attribute-fidelity true
         ATTR mimeMediaType document-format application/pdf
         ATTR name job-name Card-and-Envelope
         GROUP job-attributes-tag
         ATTR keyword sides one-sided
         ATTR keyword print-scaling none
         ATTR integer number-up 1
         ATTR enum orientation-requested 3
         ATTR integer copies 1
         ATTR name job-sheets none,none\(quality)
         ATTR collection media-col {
          MEMBER collection media-size {
           MEMBER integer x-dimension \(size.width)
           MEMBER integer y-dimension \(size.height)
          }
          MEMBER keyword media-source \(profile.feed.rawValue)
          MEMBER keyword media-type \(profile.mediaType)
          MEMBER integer media-bottom-margin \(margin)
          MEMBER integer media-left-margin \(margin)
          MEMBER integer media-right-margin \(margin)
          MEMBER integer media-top-margin \(margin)
         }\(document)
         STATUS successful-ok
        }

        """
    }

    public func command(_ operation: JobOperation, ticketFile: URL) -> [String] {
        queue.ippCommand(timeout: 15, ticket: ticketFile, pdf: operation == .print ? pdf : nil)
    }
}

public struct CapabilityReport {
    fileprivate let attributes: [String: Any]

    public var summary: [String: Any] {
        let keys = ["printer-make-and-model", "printer-is-accepting-jobs", "printer-state", "sides-default",
                    "sides-supported", "media-source-supported", "media-type-supported", "media-size-supported",
                    "media-col-supported", "media-col-ready", "print-scaling-supported", "document-format-supported",
                    "orientation-requested-supported", "job-creation-attributes-supported", "operations-supported"]
        return attributes.filter { keys.contains($0.key) }
    }

    public func check(_ profile: PrintProfile, style: PrintStyle = .automatic) throws {
        try profile.validate()
        guard (attributes["printer-make-and-model"] as? String)?.localizedCaseInsensitiveContains("ET-8550") == true else {
            throw PrintingError("The queue does not identify itself as an ET-8550.")
        }
        let constraints = ["media-source-supported": profile.feed.rawValue, "media-type-supported": profile.mediaType,
                           "sides-supported": "one-sided", "print-scaling-supported": "none",
                           "document-format-supported": "application/pdf"]
        for (key, value) in constraints {
            guard values(attributes[key], as: String.self).contains(value) else {
                throw PrintingError("The queue does not advertise \(value) in \(key).")
            }
        }
        if style == .highQualityMonochrome {
            guard values(attributes["print-quality-supported"], as: Int.self).contains(5),
                  values(attributes["print-color-mode-supported"], as: String.self).contains("monochrome") else {
                throw PrintingError("The queue must support High quality and monochrome printing.")
            }
        }
        guard values(attributes["operations-supported"], as: Int.self).contains(4),
              values(attributes["orientation-requested-supported"], as: Int.self).contains(3) else {
            throw PrintingError("This queue must advertise Validate-Job and portrait orientation.")
        }
        let requiredMediaFields: Set<String> = ["media-size", "media-source", "media-type"]
        guard requiredMediaFields.isSubset(of: Set(values(attributes["media-col-supported"], as: String.self))) else {
            throw PrintingError("The queue does not advertise explicit IPP media size, feed, and type selection.")
        }
        let sizes = values(attributes["media-size-supported"], as: [String: Any].self)
        let size = profile.paper.sizeIPP
        guard sizes.contains(where: { contains(size.width, in: $0["x-dimension"]) && contains(size.height, in: $0["y-dimension"]) }) else {
            throw PrintingError("The queue does not advertise the specified media dimensions or a matching custom size range.")
        }
    }

    public var acceptsJobs: Bool { attributes["printer-is-accepting-jobs"] as? Bool == true }

    private func values<T>(_ value: Any?, as: T.Type) -> [T] {
        if let array = value as? [T] { return array }
        if let value = value as? T { return [value] }
        return []
    }

    private func contains(_ expected: Int, in size: Any?) -> Bool {
        if let size = size as? Int { return size == expected }
        guard let range = size as? [String: Int], let lower = range["lower"], let upper = range["upper"] else { return false }
        return lower <= expected && expected <= upper
    }
}

private struct IPPReply {
    let status: String
    let attributes: [String: Any]
    let success: Bool
}

public struct CUPSClient {
    private let runner: NativeRunner
    public init(runner: @escaping NativeRunner = runNative) { self.runner = runner }

    public func queues() throws -> String {
        try readCommand("/usr/bin/lpstat", ["-h", "/var/run/cupsd", "-p"])
    }

    public func queueOptions(_ queue: CUPSQueue) throws -> String {
        try readCommand("/usr/bin/lpoptions", ["-h", "/var/run/cupsd", "-p", queue.name, "-l"])
    }

    public func capabilities(_ queue: CUPSQueue, scratch: URL) throws -> CapabilityReport {
        let ticket = scratch.appendingPathComponent("get-printer-attributes.test")
        let query = """
        {
         NAME "Read ET-8550 CUPS capabilities"
         OPERATION Get-Printer-Attributes
         VERSION 2.0
         GROUP operation-attributes-tag
         ATTR charset attributes-charset utf-8
         ATTR naturalLanguage attributes-natural-language en
         ATTR uri printer-uri $queue_uri
         ATTR mimeMediaType document-format application/pdf
         ATTR keyword requested-attributes printer-make-and-model,printer-is-accepting-jobs,printer-state,sides-default,sides-supported,media-source-supported,media-type-supported,media-size-supported,media-col-supported,media-col-database,media-col-ready,print-scaling-supported,document-format-supported,orientation-requested-supported,job-creation-attributes-supported,operations-supported,print-quality-supported,print-color-mode-supported
         STATUS successful-ok
        }

        """
        try Data(query.utf8).write(to: ticket, options: .withoutOverwriting)
        let reply = try request(queue.ippCommand(timeout: 8, ticket: ticket))
        guard reply.success else { throw PrintingError("Get-Printer-Attributes returned \(reply.status).") }
        return CapabilityReport(attributes: reply.attributes)
    }

    public func validate(_ job: IPPJob, scratch: URL) throws {
        let ticket = scratch.appendingPathComponent("validate.test")
        try Data(job.ticket(.validate).utf8).write(to: ticket, options: .withoutOverwriting)
        let reply = try request(job.command(.validate, ticketFile: ticket))
        guard reply.success, reply.attributes["job-id"] == nil else {
            throw PrintingError("Validate-Job did not accept these exact settings (\(reply.status)).")
        }
    }

    public func submit(_ job: IPPJob, scratch: URL, confirm: (String) throws -> Bool) throws -> Int {
        let before = try pdfDigest(job.pdf)
        try validatePreparedPDF(job.pdf, size: job.profile.paper.sizePoints)
        // Require a fresh, document-free validation as part of the submission entry point.
        let capability = try capabilities(job.queue, scratch: scratch)
        try capability.check(job.profile, style: job.style)
        guard capability.acceptsJobs else { throw PrintingError("The queue is not accepting jobs.") }
        try validate(job, scratch: scratch)
        let ticket = job.ticket(.print)
        let approvalDigest = SHA256.hash(data: Data((before + ticket + job.queue.uri + job.pdf.path).utf8))
        let phrase = "PRINT \(job.queue.name) \(approvalDigest.prefix(6).map { String(format: "%02x", $0) }.joined())"
        guard try confirm(phrase) else { throw PrintingError("Print cancelled. No job was submitted.") }
        guard try pdfDigest(job.pdf) == before else { throw PrintingError("Prepared PDF changed during confirmation.") }
        let file = scratch.appendingPathComponent("print.test")
        try Data(ticket.utf8).write(to: file, options: .withoutOverwriting)
        do {
            let reply = try request(job.command(.print, ticketFile: file))
            guard reply.success, let id = reply.attributes["job-id"] as? Int, id > 0 else {
                throw PrintingError("CUPS response was \(reply.status) and did not confirm a job ID.")
            }
            return id
        } catch {
            throw PrintingError("Submission could not be confirmed. Check the CUPS queue before retrying. \(error.localizedDescription)")
        }
    }

    private func readCommand(_ path: String, _ arguments: [String]) throws -> String {
        let result = try runner(path, arguments)
        guard result.status == 0 else { throw PrintingError("\(URL(fileURLWithPath: path).lastPathComponent) failed (\(result.status)).") }
        return String(decoding: result.output, as: UTF8.self)
    }

    private func request(_ command: [String]) throws -> IPPReply {
        let result = try runner(command[0], Array(command.dropFirst()))
        guard let plist = try? PropertyListSerialization.propertyList(from: result.output, format: nil),
              let root = plist as? [String: Any], let tests = root["Tests"] as? [[String: Any]], tests.count == 1,
              let test = tests.first, let status = test["StatusCode"] as? String else {
            throw PrintingError("No readable IPP response. Check access to the local CUPS service.")
        }
        var attributes: [String: Any] = [:]
        for group in test["ResponseAttributes"] as? [[String: Any]] ?? [] {
            attributes.merge(group) { _, last in last }
        }
        return IPPReply(status: status, attributes: attributes,
                        success: status == "successful-ok" && result.status == 0 && test["Successful"] as? Bool == true)
    }
}

public func pdfDigest(_ url: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        .map { String(format: "%02x", $0) }.joined()
}

public func shellCommand(_ arguments: [String]) -> String {
    arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
}
