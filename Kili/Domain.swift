import Foundation

struct KiliFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Person: Decodable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var bio: String
    var avatar: String?
    var cover: String?

    private static let bundledArtwork: [String: String] = {
        guard let url = Bundle.main.url(forResource: "ProfileArtwork", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return names
    }()

    private var artworkName: String? { avatar.flatMap { Self.bundledArtwork[$0] } }
    var avatarPath: String? { artworkName.map { "artwork/" + $0 + "Portrait" } ?? avatar }
    var coverPath: String? { cover ?? artworkName.map { "artwork/" + $0 + "Cover" } ?? avatar }
}
struct Clip: Decodable, Identifiable, Hashable {
    let id: UUID
    let author: UUID
    let caption: String
    let category: String
    let bundle: String?
    let media: String?
    let cover: String?
    let shareable: Bool
    let created_at: Date
    var share_count: Int
}
struct Reaction: Decodable, Hashable { let actor: UUID; let video: UUID }
struct Relation: Decodable, Hashable { let actor: UUID; let person: UUID }
struct Remark: Decodable, Identifiable, Hashable {
    let id: UUID; let actor: UUID; let video: UUID; let body: String; let created_at: Date
}
struct ChatMessage: Decodable, Identifiable, Hashable {
    let id: UUID; let actor: UUID; let person: UUID; let body: String
    let video: UUID?; let created_at: Date; var read_at: Date?

    var preview: String { video != nil || body.isEmpty ? "Shared a post" : body }

    func isNewer(than other: ChatMessage) -> Bool {
        if created_at != other.created_at { return created_at > other.created_at }
        return id.uuidString > other.id.uuidString
    }
}

struct InboxThread: Identifiable {
    let id: UUID
    var latest: ChatMessage
    let pinned: Bool
    let markedUnread: Bool
    var unreadCount = 0
    var matchingMessage: ChatMessage?
    var previewMessage: ChatMessage { matchingMessage ?? latest }
    var badgeCount: Int { max(unreadCount, markedUnread ? 1 : 0) }
}

struct InboxPreferences {
    var pinned: Set<String> = []
    var markedUnread: Set<String> = []
    var hiddenThrough: [String: Double] = [:]

    init(account: UUID? = nil) {
        guard let account else { return }
        let defaults = UserDefaults.standard
        let saved = defaults.dictionary(forKey: "inbox.preferences." + account.uuidString)
        pinned = Set(saved?["pinned"] as? [String] ?? [])
        markedUnread = Set(saved?["markedUnread"] as? [String] ?? [])
        hiddenThrough = saved?["hiddenThrough"] as? [String: Double]
            ?? defaults.dictionary(forKey: "inbox.hidden." + account.uuidString) as? [String: Double] ?? [:]
    }

    func save(for account: UUID) {
        UserDefaults.standard.set(["pinned": Array(pinned), "markedUnread": Array(markedUnread),
                                   "hiddenThrough": hiddenThrough] as [String: Any],
                                  forKey: "inbox.preferences." + account.uuidString)
    }
}
struct CallRecord: Decodable, Identifiable, Hashable {
    let id: UUID; let actor: UUID; let person: UUID; let offer: String
    let answer: String?; let ended: Bool; let created_at: Date
}
struct AssistantReply: Decodable { let text: String; let seconds: Int }
struct WalletRecord: Decodable {
    let coins: Int
    let seconds: Int
    let ai_pass_until: Date?
}
struct ReportRecord: Decodable, Identifiable {
    let id: UUID
    let kind: String
    let subject: UUID
    let subject_label: String
    let reason: String
    let created_at: Date
    var withdrawn_at: Date?

    var title: String {
        subject_label.isEmpty ? "\(kind) · \(subject.uuidString.prefix(8))" : subject_label
    }
}
enum EntryStage { case welcome, returning, account, main }

extension UUID {
    var wire: String { uuidString.lowercased() }
}

