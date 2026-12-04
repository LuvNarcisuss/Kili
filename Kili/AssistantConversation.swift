import Foundation
import Combine

struct HelperMessage: Codable, Identifiable {
    var id = UUID()
    let text: String
    let mine: Bool
    var time = Date()
}

@MainActor
final class AssistantConversation: ObservableObject {
    struct Record: Codable {
        var messages: [HelperMessage] = []
        var draft = ""
        var pending: HelperMessage?
    }

    @Published private(set) var record: Record
    @Published private(set) var sending = false
    let topic: String
    private let file: URL

    static func directory(for account: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "AssistantChats", directoryHint: .isDirectory)
            .appending(path: account.uuidString, directoryHint: .isDirectory)
    }

    init(directory: URL, topic: String, prompt: String) throws {
        self.topic = topic
        file = directory.appendingPathComponent(topic).appendingPathExtension("json")
        do {
            record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            record = Record(draft: prompt)
        }
    }

    private func save(_ next: Record) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        record = next
    }

    func edit(_ text: String) throws {
        guard !sending, text != record.draft else { return }
        var next = record
        next.draft = text
        // Keep the live draft available if the device cannot write right now.
        record = next
        try save(next)
    }

    var canRetry: Bool {
        guard let pending = record.pending else { return false }
        return pending.text == record.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func beginSend() throws -> (message: HelperMessage, input: String) {
        let text = record.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sending, !text.isEmpty else { throw KiliFailure("Enter a message.") }
        guard text.utf16.count <= 2000 else { throw KiliFailure("Keep your message within 2,000 characters.") }
        var next = record
        let message = record.pending.flatMap { $0.text == text ? $0 : nil } ?? HelperMessage(text: text, mine: true)
        next.pending = message
        try save(next)
        sending = true
        let context = next.messages.suffix(4).map { ($0.mine ? "User: " : "Assistant: ") + String(decoding: $0.text.utf16.prefix(900), as: UTF16.self) }
        return (message, (context + ["User: " + text]).joined(separator: "\n\n"))
    }

    func finish(_ message: HelperMessage, reply: String) throws {
        guard record.pending?.id == message.id else { return }
        var next = record
        next.messages += [message, HelperMessage(text: reply, mine: false)]
        next.pending = nil
        next.draft = ""
        try save(next)
    }

    func endSend() { sending = false }
}
