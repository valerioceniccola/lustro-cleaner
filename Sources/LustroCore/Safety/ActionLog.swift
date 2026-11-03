import Foundation

/// Una riga del registro (§5.6). In modalità prova `dryRun` è vero e nessun file è stato toccato.
public struct LogEntry: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public let date: Date
    public let category: String
    public let item: String
    public let action: String
    public let bytes: Int64
    public let result: String
    public var trashURL: String?
    public var command: String?
    /// Output del comando ufficiale (stdout e stderr, accorciati).
    public var output: String?
    public let dryRun: Bool

    public init(date: Date = Date(), category: String, item: String, action: String, bytes: Int64,
                result: String, trashURL: String? = nil, command: String? = nil, output: String? = nil, dryRun: Bool) {
        self.date = date
        self.category = category
        self.item = item
        self.action = action
        self.bytes = bytes
        self.result = result
        self.trashURL = trashURL
        self.command = command
        self.output = output
        self.dryRun = dryRun
    }

    public var isOK: Bool { result == "ok" || result == "verified" }
}

/// Il registro delle azioni, una riga JSON per azione in `~/Library/Application Support/Lustro/log.jsonl`.
public struct ActionLog: Sendable {
    public let url: URL

    public static var standard: ActionLog {
        ActionLog(url: Scanner.storeURL.deletingLastPathComponent().appendingPathComponent("log.jsonl"))
    }

    public init(url: URL) { self.url = url }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    public func append(_ entries: [LogEntry]) throws {
        guard !entries.isEmpty else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        for e in entries {
            data.append(try Self.encoder.encode(e))
            data.append(0x0A)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url, options: .atomic)
        }
    }

    /// Svuota il registro. Riguarda solo il file di Lustro, non tocca nient'altro.
    public func clear() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try Data().write(to: url, options: .atomic)
    }

    /// Tutte le righe leggibili, dalla più recente. Le righe rovinate si saltano.
    public func read() -> [LogEntry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? dec.decode(LogEntry.self, from: Data($0.utf8)) }.reversed()
    }
}
