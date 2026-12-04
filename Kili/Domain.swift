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
    var editorial: Bool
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
    let video: UUID?; let created_at: Date; let read_at: Date?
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
struct ReportRecord: Decodable { let kind: String; let subject: UUID }
enum EntryStage { case welcome, returning, account, main }

extension UUID {
    var wire: String { uuidString.lowercased() }
}

