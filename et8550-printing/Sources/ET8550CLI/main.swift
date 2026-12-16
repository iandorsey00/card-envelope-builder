import Darwin
import ET8550Printing
import Foundation

private let help = """
ET-8550 printing module

  et8550-print discover [--queue QUEUE]
  et8550-print calibration --profile FILE --output PDF [--pattern PATTERN]
  et8550-print calibration-print --queue QUEUE --profile FILE --pattern PATTERN --results-dir DIR
  et8550-print record-calibration --results-dir DIR --observation JSON
  et8550-print dry-run --queue QUEUE --profile FILE --pdf PDF [--preview PDF]
  et8550-print validate --queue QUEUE --profile FILE --pdf PDF
  et8550-print print --queue QUEUE --profile FILE --pdf PDF

Job options: --pages 1,3-5 --rotation 0|90|180|270 --feed rear|manual|main
             --offset-x-pt POINTS --offset-y-pt POINTS
Validation sends job settings only. Print requires a typed confirmation in a terminal.
Calibration patterns: letter-plain, letter-plain-long, letter-cardstock, envelope-front, envelope-back.
"""

private func options(_ arguments: [String], allowed: Set<String>) throws -> [String: String] {
    guard arguments.count % 2 == 0 else { throw PrintingError("Each option needs one value.") }
    var result: [String: String] = [:]
    for index in stride(from: 0, to: arguments.count, by: 2) {
        let key = arguments[index]
        guard key.hasPrefix("--"), allowed.contains(key), result[key] == nil else {
            throw PrintingError("Unknown or repeated option \(key).")
        }
        result[key] = arguments[index + 1]
    }
    return result
}

private func require(_ values: [String: String], _ option: String) throws -> String {
    guard let value = values[option], !value.isEmpty else { throw PrintingError("Supply \(option).") }
    return value
}

private func parsePattern(_ value: String) throws -> CalibrationPattern {
    guard let pattern = CalibrationPattern(rawValue: value) else { throw PrintingError("Unknown calibration pattern \(value).") }
    return pattern
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("et8550-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    return directory
}

private func show(_ job: IPPJob, prepared: PreparedPDF, scratch: URL) throws {
    let settings = job.profile
    print("Queue: \(job.queue.name)")
    print("Profile: \(settings.id) revision \(settings.revision), schema \(settings.schemaVersion)")
    print("Source pages in output order: \(prepared.sourcePages.map(String.init).joined(separator: ", "))")
    print("Prepared sheet: \(prepared.sizePoints.width) × \(prepared.sizePoints.height) pt")
    print("Artwork rotation: \(settings.rotation)° clockwise; calibration: \(settings.offsetXPoints) pt right, \(settings.offsetYPoints) pt up")
    print("Artwork scale compensation (sheet axes): X \(settings.scaleCompensation?.x ?? 1), Y \(settings.scaleCompensation?.y ?? 1)")
    print("Prepared PDF SHA-256: \(try pdfDigest(job.pdf))")
    print("Paper feed: \(settings.feed.loadingInstruction)")
    print("Printer control-panel Thick Paper: confirm \(settings.thickPaper ? "ON" : "OFF").")
    print("Exact prospective command (temporary inputs):")
    print(shellCommand(job.command(.print, ticketFile: scratch.appendingPathComponent("print.test"))))
    print(job.ticket(.print), terminator: "")
}

private func main(_ arguments: [String]) throws {
    guard let action = arguments.first, !["--help", "-h", "help"].contains(action) else { print(help); return }
    let args = Array(arguments.dropFirst())
    let client = CUPSClient()
    switch action {
    case "discover":
        let opts = try options(args, allowed: ["--queue"])
        guard let name = opts["--queue"] else { print(try client.queues(), terminator: ""); return }
        let queue = try CUPSQueue(name)
        let scratch = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let capabilities = try client.capabilities(queue, scratch: scratch)
        let json = try JSONSerialization.data(withJSONObject: capabilities.summary, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: json, as: UTF8.self))
        print("\nCUPS driver option names and marked defaults:")
        print(try client.queueOptions(queue), terminator: "")
    case "calibration":
        let opts = try options(args, allowed: ["--profile", "--output", "--pattern"])
        let profile = try PrintProfile.load(URL(fileURLWithPath: try require(opts, "--profile")))
        let output = URL(fileURLWithPath: try require(opts, "--output"))
        let pattern = try opts["--pattern"].map(parsePattern)
            ?? (profile.paper == .envelope6x9 ? .envelopeFront : profile.thickPaper ? .letterCardstock : .letterPlain)
        try pattern.check(profile)
        try makeCalibrationPDF(output, pattern: pattern)
        print("Created uncompensated calibration source \(output.path)")
    case "record-calibration":
        let opts = try options(args, allowed: ["--results-dir", "--observation"])
        let store = try CalibrationStore(directory: URL(fileURLWithPath: try require(opts, "--results-dir")))
        let observationFile = URL(fileURLWithPath: try require(opts, "--observation"))
        let observation = try JSONDecoder().decode(CalibrationObservation.self, from: Data(contentsOf: observationFile))
        print("Recorded \(try store.record(observation).path)")
        if observation.feed == .jam || observation.suspectedPrintheadContact {
            print("Calibration is stopped after a jam or suspected printhead contact.")
        }
    case "calibration-print":
        let opts = try options(args, allowed: ["--queue", "--profile", "--pattern", "--results-dir"])
        let queue = try CUPSQueue(try require(opts, "--queue"))
        let profile = try PrintProfile.load(URL(fileURLWithPath: try require(opts, "--profile")))
        let pattern = try parsePattern(try require(opts, "--pattern"))
        try pattern.check(profile)
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
            throw PrintingError("Physical calibration requires an interactive terminal.")
        }
        let store = try CalibrationStore(directory: URL(fileURLWithPath: try require(opts, "--results-dir")))
        try store.requireReady()
        let scratch = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let patternPDF = scratch.appendingPathComponent("pattern.pdf")
        let output = scratch.appendingPathComponent("prepared.pdf")
        try makeCalibrationPDF(patternPDF, pattern: pattern)
        let prepared = try preparePDF(input: patternPDF, output: output, profile: profile, pages: "1")
        let job = try IPPJob(queue: queue, profile: profile, pdf: output)
        print("Calibration pattern: \(pattern.rawValue). One sheet, one side, one copy.")
        try show(job, prepared: prepared, scratch: scratch)
        var run: CalibrationRun?
        let jobID = try client.submit(job, scratch: scratch) { phrase in
            print("Local CUPS accepted Validate-Job. Confirm the printer is ready, the correct stock is loaded, and someone is at the printer.")
            print("If a jam or suspected printhead contact occurs, select Cancel on the printer LCD and stop testing.")
            print("To submit this test only, type exactly: \(phrase)")
            guard readLine() == phrase else { return false }
            run = try store.begin(pattern: pattern, job: job)
            return true
        }
        print("CUPS accepted calibration job \(jobID). Verify the physical result before recording it.")
        if let run { try store.submitted(run, jobID: jobID) }
    case "dry-run", "validate", "print":
        var allowed: Set<String> = ["--queue", "--profile", "--pdf", "--pages", "--rotation", "--feed", "--offset-x-pt", "--offset-y-pt"]
        if action == "dry-run" { allowed.insert("--preview") }
        let opts = try options(args, allowed: allowed)
        let queue = try CUPSQueue(try require(opts, "--queue"))
        var profile = try PrintProfile.load(URL(fileURLWithPath: try require(opts, "--profile")))
        if let feed = opts["--feed"] {
            guard let selected = Feed(rawValue: feed) else { throw PrintingError("Choose rear, manual or main (Cassette 2) feed.") }
            profile.feed = selected
        }
        if let rotation = opts["--rotation"] {
            guard let degrees = Int(rotation) else { throw PrintingError("Rotation must be an integer quarter turn.") }
            profile.rotation = degrees
        }
        if let x = opts["--offset-x-pt"] {
            guard let distance = Double(x) else { throw PrintingError("X offset must be a number of points.") }
            profile.offsetXPoints = distance
        }
        if let y = opts["--offset-y-pt"] {
            guard let distance = Double(y) else { throw PrintingError("Y offset must be a number of points.") }
            profile.offsetYPoints = distance
        }
        let scratch = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let output = scratch.appendingPathComponent("prepared.pdf")
        let result = try preparePDF(input: URL(fileURLWithPath: try require(opts, "--pdf")), output: output,
                                    profile: profile, pages: opts["--pages"])
        let job = try IPPJob(queue: queue, profile: profile, pdf: output)
        try show(job, prepared: result, scratch: scratch)
        switch action {
        case "dry-run":
            if let preview = opts["--preview"] {
                try FileManager.default.copyItem(at: output, to: URL(fileURLWithPath: preview))
                print("Saved prepared PDF preview to \(preview).")
            }
            print("Dry run completed without contacting CUPS or writing a Print-Job ticket.")
        case "validate":
            let capability = try client.capabilities(queue, scratch: scratch)
            try capability.check(profile)
            try client.validate(job, scratch: scratch)
            print("Local CUPS accepted Validate-Job (no document sent, no job created).")
        default:
            guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
                throw PrintingError("Physical printing requires an interactive terminal.")
            }
            let id = try client.submit(job, scratch: scratch) { phrase in
                print("Local CUPS accepted Validate-Job. Confirm the selected feed, loaded size and media type, and the Thick Paper setting above.")
                print("To submit one physical copy, type exactly: \(phrase)")
                return readLine() == phrase
            }
            print("CUPS accepted job \(id).")
        }
    default:
        throw PrintingError("Unknown command \(action). See --help.")
    }
}

do {
    try main(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data(("Error: \(error.localizedDescription)\n").utf8))
    exit(1)
}
