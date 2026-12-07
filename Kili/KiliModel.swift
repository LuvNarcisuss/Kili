import Foundation
import SwiftUI

@MainActor
final class KiliModel: ObservableObject {
    @Published private(set) var entry: EntryStage = .welcome
    private(set) var accountEmail: String?
    @Published private(set) var userID: UUID? {
        didSet { if oldValue != userID { inboxPreferences = InboxPreferences(account: userID) } }
    }
    @Published private var inboxPreferences = InboxPreferences()
    @Published private(set) var profiles: [Person] = []
    @Published private(set) var videos: [Clip] = []
    @Published private(set) var likes: [Reaction] = []
    @Published private(set) var bookmarks: [Reaction] = []
    @Published private(set) var comments: [Remark] = []
    @Published private(set) var follows: [Relation] = []
    @Published private(set) var blocks: [Relation] = []
    @Published private(set) var requests: [Relation] = []
    @Published private(set) var hasLoadedInbox = false
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var calls: [CallRecord] = []
    @Published private(set) var coins = 0
    @Published private(set) var passUntil: Date?
    @Published private(set) var seconds = 0

    private var assistantConversations: [String: AssistantConversation] = [:]
    private var assistantClockQueue: Task<Void, Never>?

    func conversation(topic: String, prompt: String) throws -> AssistantConversation {
        let account = try identity()
        if let existing = assistantConversations[topic] { return existing }
        let chat = try AssistantConversation(directory: AssistantConversation.directory(for: account), topic: topic, prompt: prompt)
        assistantConversations[topic] = chat
        return chat
    }

    private var credentials: Credentials?
    private var generation = UUID()
    private var latestRefresh = 0
    private var latestInbox = 0
    private var nextWalletRead = 0
    private var appliedWalletRead = 0
    @Published private(set) var reports: [ReportRecord] = []
    private(set) var reportedVideos = Set<UUID>()
    private var pendingActions = Set<String>()
    private let portraits: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    private var portraitRequests: [String: Task<UIImage, Error>] = [:]
    private var signedImages: [String:(URL,Date)] = [:]
    @Published private(set) var resumingAccount = false
    private let notices = NoticePresenter()

    init() {
        do {
            if try SessionVault.load() != nil { entry = .returning }
        } catch {
            alert(error.localizedDescription)
        }
    }

    var friends: [Person] {
        guard let me = userID else { return [] }
        let outgoing = Set(follows.filter { $0.actor == me }.map(\.person))
        let incoming = Set(follows.filter { $0.person == me }.map(\.actor))
        let blocked = Set(blocks.filter { $0.actor == me }.map(\.person))
        let mutual = outgoing.intersection(incoming).subtracting(blocked)
        return profiles.filter { mutual.contains($0.id) }
    }
    func person(_ id: UUID) -> Person? { profiles.first { $0.id == id } }
    private func client() throws -> KiliAPI {
        try KiliAPI(config: CloudConfig.load(), credentials: credentials)
    }
    private func identity() throws -> UUID {
        guard let id = userID else { throw KiliFailure("Sign in to continue.") }
        return id
    }
    func alert(_ message: String) { notices.show("Kili", message:message) }
    func notice(_ title: String,_ message: String,onCancel: (() -> Void)? = nil,onOK: (() -> Void)? = nil) {
        notices.show(title,message:message,onCancel:onCancel,action:onOK)
    }
    func walletNotice(_ title: String, _ message: String, for account: UUID) {
        let session = generation
        notices.show(title, message: message, canPresent: { [weak self] in
            self?.userID == account && self?.generation == session
        })
    }
    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        let prior = generation
        Task {
            do { try await operation() }
            catch is CancellationError { }
            catch let error as URLError where error.code == .cancelled { }
            catch { if prior == generation { alert(error.localizedDescription) } }
        }
    }
    @discardableResult func requireAccount() -> Bool {
        guard userID == nil else { return true }
        notices.show("Sign in to continue",message:"Use your Kili account for this action.",button:"Sign in",onCancel:{}) { self.beginSignIn() }
        return false
    }
    func beginSignIn() {
        entry = .account
    }

    func continueSavedAccount() {
        guard entry == .returning, !resumingAccount else { return }
        resumingAccount = true
        perform {
            defer { self.resumingAccount = false }
            guard let session = try SessionVault.load() else {
                self.beginSignIn()
                return
            }
            try await self.open(session)
        }
    }

    func switchAccount() {
        guard entry == .returning, !resumingAccount else { return }
        do {
            try SessionVault.clear()
            beginSignIn()
        } catch {
            alert(error.localizedDescription)
        }
    }

    private func consent(on service: KiliAPI, user: UUID) async throws {
        let rev = "kili-2f8eb7c243ff15e3"
        try await service.add("consents",["actor":user.wire,"revision":rev],ignoreDuplicates:true)
    }
    func signUp(email:String,password:String) async throws {
        let service = try KiliAPI(config:CloudConfig.load(),credentials:nil)
        let data = try await service.call("auth/v1/signup",method:"POST",json:[
            "email":email,"password":password,"data":["kili_terms":"kili-2f8eb7c243ff15e3"]
        ])
        try await finishAuthentication(data, service: service, registered: true)
    }
    func signIn(email:String,password:String) async throws {
        let service = try KiliAPI(config:CloudConfig.load(),credentials:nil)
        let data = try await service.call("functions/v1/email-sign-in", method: "POST",
                                          json: ["email": email, "password": password])
        try await finishAuthentication(data, service: service, registered: false)
    }
    func confirmPasswords(initial: String, onCancel: @escaping () -> Void, onConfirm: @escaping (String, String) -> Void) {
        notices.confirmPasswords(initial: initial, onCancel: onCancel, onConfirm: onConfirm)
    }
    private func finishAuthentication(_ data: Data, service: KiliAPI, registered: Bool) async throws {
        let session = try KiliAPI.decode(LoginSession.self, data)
        let signed = KiliAPI(config:service.config,credentials:Credentials(session))
        try await consent(on:signed,user:session.user.id)
        try await open(session, registered: registered)
    }
    private func open(_ session:LoginSession, registered: Bool = false) async throws {
        let auth = Credentials(session)
        let service = try KiliAPI(config:CloudConfig.load(),credentials:auth)
        let rows: [Person] = try await service.rows("profiles",["id":"eq."+session.user.id.wire])
        guard rows.count == 1 else { throw KiliFailure("Your profile could not be loaded. Please sign in again.") }
        // Persist the original grant before refresh only when it is still current.
        if session.expires_at > Date().timeIntervalSince1970 + 90 { try SessionVault.save(session) }
        await credentials?.invalidate()
        assistantConversations.removeAll()
        credentials = auth
        generation = UUID()
        accountEmail = session.user.email
        userID = session.user.id
        profiles = rows
        entry = .main
        if registered { notice("Registration successful", "") }
        Task { try? await self.cleanRetiredAvatars(service, owner: session.user.id) }
        do { try await refresh() } catch { alert(error.localizedDescription) }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorPurchaseProof.enabled, userID == session.user.id {
            do {
                try SimulatorPurchaseProof.prepareEnrollment(owner: session.user.id)
                try await KiliPurchases.shared.reconcilePreviousPurchases(self)
                try await refreshWallet()
            } catch { walletNotice("Wallet", error.localizedDescription, for: session.user.id) }
        }
        #endif
    }
    func signOut() async throws {
        var remoteConfirmed = true
        if credentials != nil {
            do { _ = try await client().call("auth/v1/logout",method:"POST",query:["scope":"local"]) }
            catch { remoteConfirmed = false }
        }
        try await closeAccount()
        if !remoteConfirmed { alert("You are signed out on this iPhone. The server could not confirm the remote sign-out.") }
    }
    func deleteAccount() async throws {
        let account = try identity()
        _ = try await client().call("functions/v1/delete-account",method:"POST",json:["confirm":true])
        try await closeAccount()
        UserDefaults.standard.removeObject(forKey: "inbox.preferences." + account.uuidString)
        UserDefaults.standard.removeObject(forKey: "inbox.hidden." + account.uuidString)
        UserDefaults.standard.removeObject(forKey: groqSharingKey(for: account))
        UserDefaults.standard.removeObject(forKey: "assistant.lastTopic." + account.uuidString)
        do { try FileManager.default.removeItem(at: AssistantConversation.directory(for: account)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        catch { alert("Your account was deleted, but its chat history could not be removed from this iPhone.") }
    }
    private func closeAccount() async throws {
        await credentials?.invalidate()
        credentials = nil
        assistantConversations.removeAll()
        generation = UUID()
        hasLoadedInbox = false
        accountEmail = nil
        userID = nil
        profiles = []; videos = []; comments = []; follows = []; likes = []; bookmarks = []
        blocks = []; requests = []; messages = []; calls = []; coins = 0; seconds = 0; passUntil = nil
        for request in portraitRequests.values { request.cancel() }
        portraitRequests.removeAll()
        portraits.removeAllObjects()
        signedImages = [:]; pendingActions.removeAll(); reportedVideos.removeAll(); reports.removeAll()
        entry = .welcome
        do { try SessionVault.clear() }
        catch { alert("Your session closed, but this iPhone could not remove the saved sign-in. Unlock the device and try again.") }
    }

    func refresh() async throws {
        _ = try await refreshFeed()
    }

    func refreshFeed() async throws -> Bool {
        let owner = generation
        latestRefresh += 1
        let ticket = latestRefresh
        latestInbox += 1
        let inboxTicket = latestInbox
        nextWalletRead += 1
        let walletTicket = nextWalletRead
        let api = try client()
        async let people: [Person] = api.rows("profiles",["order":"id.asc"])
        async let clips: [Clip] = api.rows("videos",["order":"created_at.desc,id.asc"])
        async let hearts: [Reaction] = api.rows("likes",["order":"actor.asc,video.asc"])
        async let notes: [Remark] = api.rows("comments",["order":"created_at.asc,id.asc"])
        async let following: [Relation] = api.rows("follows",["order":"actor.asc,person.asc"])
        var saves = [Reaction](), excluded = [Relation](), invitations = [Relation](), inbox = [ChatMessage]()
        var reported = [ReportRecord](), balance = [WalletRecord]()
        if let me = userID {
            async let a: [Reaction] = api.rows("bookmarks",["actor":"eq."+me.wire,"order":"video.asc"])
            async let b: [Relation] = api.rows("blocks",["order":"person.asc"])
            async let r: [Relation] = api.rows("requests",["order":"actor.asc,person.asc"])
            async let m: [ChatMessage] = api.rows("messages",["order":"created_at.asc,id.asc"])
            async let w: [WalletRecord] = api.rows("wallets",["actor":"eq."+me.wire])
            async let v: [ReportRecord] = api.rows("report_history",["actor":"eq."+me.wire,"order":"created_at.desc,id.desc"])
            (saves,excluded,invitations,inbox,balance,reported) = try await (a,b,r,m,w,v)
        }
        let results = try await (people,clips,hearts,notes,following)
        guard owner == generation, ticket == latestRefresh else { return false }
        reports = reported
        let activeReports = reported.filter { $0.withdrawn_at == nil }
        reportedVideos = Set(activeReports.filter { $0.kind == "Video" }.map(\.subject))
        let hiddenNotes = Set(activeReports.filter { $0.kind == "Comment" }.map(\.subject))
        let blockedPeople = Set(excluded.map(\.person))
        videos = results.1.filter { !reportedVideos.contains($0.id) && !blockedPeople.contains($0.author) }
        likes = results.2
        comments = results.3.filter { !hiddenNotes.contains($0.id) }
        bookmarks = saves
        if inboxTicket == latestInbox {
            profiles = results.0
            follows = results.4
            blocks = excluded
            requests = invitations
            messages = inbox
            hasLoadedInbox = true
        }
        if let wallet = balance.first { applyWallet(wallet, read: walletTicket) }
        return true
    }

    func refreshWallet() async throws {
        let account = try identity()
        let session = generation
        nextWalletRead += 1
        let ticket = nextWalletRead
        let rows: [WalletRecord] = try await client().rows("wallets", ["actor": "eq." + account.wire])
        guard session == generation else { throw CancellationError() }
        guard rows.count == 1, let wallet = rows.first else {
            throw KiliFailure("Your wallet could not be loaded. Pull down to try again.")
        }
        applyWallet(wallet, read: ticket)
    }

    private func applyWallet(_ wallet: WalletRecord, read: Int) {
        guard read > appliedWalletRead else { return }
        appliedWalletRead = read
        coins = wallet.coins
        passUntil = wallet.ai_pass_until
        seconds = wallet.seconds + max(0, Int(ceil(wallet.ai_pass_until?.timeIntervalSinceNow ?? 0)))
    }

    func refreshInbox() async throws {
        guard let me = userID else { return }
        let owner = generation
        latestInbox += 1
        let ticket = latestInbox
        let api = try client()
        async let chats: [ChatMessage] = api.rows("messages",["order":"created_at.asc,id.asc"])
        async let relations: [Relation] = api.rows("follows",["or":"(actor.eq."+me.wire+",person.eq."+me.wire+")","order":"actor.asc,person.asc"])
        async let pending: [Relation] = api.rows("requests",["order":"actor.asc,person.asc"])
        async let blocked: [Relation] = api.rows("blocks",["order":"person.asc"])
        let updates = try await (chats,relations,pending,blocked)
        let known = Set(profiles.map(\.id))
        var participants = Set(updates.0.flatMap { [$0.actor,$0.person] })
        for list in [updates.1,updates.2,updates.3] {
            for pair in list { participants.insert(pair.actor); participants.insert(pair.person) }
        }
        let missing = participants.subtracting(known)
        var additions = [Person]()
        let ids = Array(missing)
        for start in stride(from:0,to:ids.count,by:50) {
            let values = ids[start..<min(start+50,ids.count)].map(\.wire).joined(separator:",")
            let page: [Person] = try await api.rows("profiles",["id":"in.("+values+")"])
            additions.append(contentsOf:page)
        }
        guard generation == owner, latestInbox == ticket else { return }
        profiles.append(contentsOf:additions)
        messages = updates.0
        follows = follows.filter { $0.actor != me && $0.person != me } + updates.1
        requests = updates.2
        blocks = updates.3
        hasLoadedInbox = true
    }

    private func mutate(_ key:String, onSaved: ((UUID) -> Void)? = nil, _ action:(KiliAPI,UUID) async throws -> Void) async throws {
        let id = try identity()
        let api = try client()
        let owner = generation
        guard pendingActions.insert(key).inserted else { throw KiliFailure("This action is already in progress.") }
        defer { if owner == generation { pendingActions.remove(key) } }
        try await action(api,id)
        guard generation == owner else { throw CancellationError() }
        onSaved?(id)
        do { try await refresh() }
        catch {
            if onSaved == nil, generation == owner { alert("Your change was saved. Pull to refresh to update this screen.") }
        }
        guard generation == owner else { throw CancellationError() }
    }
    private func reaction(_ table:String, clip:Clip, current:[Reaction]) async throws {
        try await mutate(table+clip.id.wire) { api,me in
            if current.contains(where:{ $0.actor == me && $0.video == clip.id }) {
                try await api.remove(table,["actor":"eq."+me.wire,"video":"eq."+clip.id.wire])
            } else { try await api.add(table,["actor":me.wire,"video":clip.id.wire],ignoreDuplicates:true) }
        }
    }
    func toggleLike(_ clip:Clip) async throws { try await reaction("likes",clip:clip,current:likes) }
    func toggleSave(_ clip:Clip) async throws { try await reaction("bookmarks",clip:clip,current:bookmarks) }
    func toggleFollow(_ person: UUID) async throws {
        if follows.contains(where: { $0.actor == userID && $0.person == person }) {
            try await unfollow(person)
        } else {
            try await mutate("follow" + person.wire) { api, me in
                try await api.add("follows", ["actor": me.wire, "person": person.wire], ignoreDuplicates: true)
            }
        }
    }

    func unfollow(_ person: UUID) async throws {
        try await mutate("follow" + person.wire) { api, me in
            try await api.remove("follows", ["actor": "eq." + me.wire, "person": "eq." + person.wire])
        }
    }
    func requestFriend(_ id:UUID) async throws {
        try await mutate("request"+id.wire) { api,me in try await api.add("requests",["actor":me.wire,"person":id.wire],ignoreDuplicates:true) }
    }
    func resolveRequest(_ actor:UUID,accept:Bool) async throws {
        try await mutate("request"+actor.wire) { api,me in
            if accept { try await api.add("follows",["actor":me.wire,"person":actor.wire],ignoreDuplicates:true) }
            try await api.remove("requests",["actor":"eq."+actor.wire,"person":"eq."+me.wire])
        }
    }
    func block(_ id: UUID, onBlocked: @escaping () -> Void = {}) async throws {
        let name = person(id)?.name ?? "This person"
        try await mutate("block" + id.wire, onSaved: { me in
            onBlocked()
            let relation = Relation(actor: me, person: id)
            if !self.blocks.contains(relation) { self.blocks.append(relation) }
            self.videos.removeAll { $0.author == id }
            self.comments.removeAll { $0.actor == id }
            self.follows.removeAll { ($0.actor == me && $0.person == id) || ($0.person == me && $0.actor == id) }
            self.requests.removeAll { $0.actor == id || $0.person == id }
            self.messages.removeAll { $0.actor == id || $0.person == id }
            self.calls.removeAll { $0.actor == id || $0.person == id }
        }) { api, me in
            guard id != me else { throw KiliFailure("You cannot block your own account.") }
            try await api.add("blocks", ["actor": me.wire, "person": id.wire], ignoreDuplicates: true)
        }
        notice("Account blocked", "\(name) has been blocked.")
    }
    func confirmUnblock(_ person: Person) {
        guard let account = userID else { return }
        let relation = Relation(actor: account, person: person.id)
        notices.show("Unblock \(person.name)?", message: "To chat again, you’ll need to follow each other.", button: "Unblock",
                     onCancel: {}, canPresent: { self.userID == account && self.blocks.contains(relation) }) {
            self.perform {
                guard self.userID == account, self.blocks.contains(relation) else { return }
                try await self.mutate("block" + person.id.wire) { api, me in
                    try await api.remove("blocks", ["actor": "eq." + me.wire, "person": "eq." + person.id.wire])
                }
            }
        }
    }
    func comment(_ text:String,on video:UUID,id:UUID = UUID()) async throws {
        try await mutate("comment"+video.wire) { api,me in
            let existing: [Remark] = try await api.rows("comments",["id":"eq."+id.wire,"actor":"eq."+me.wire])
            if !existing.isEmpty { return }
            try await api.add("comments",["id":id.wire,"actor":me.wire,"video":video.wire,"body":text])
        }
    }
    func deleteComment(_ id:UUID) async throws {
        try await mutate("remove"+id.wire) { api,me in try await api.remove("comments",["id":"eq."+id.wire,"actor":"eq."+me.wire]) }
    }
    func report(_ kind: String, subject: UUID, reason: String, onReported: @escaping () -> Void = {}) async throws {
        var receipt: ReportRecord?
        try await mutate("report" + kind + subject.wire, onSaved: { _ in
            if let receipt, !self.reports.contains(where: { $0.id == receipt.id }) {
                self.reports.insert(receipt, at: 0)
            }
            onReported()
            if kind == "Video" {
                self.reportedVideos.insert(subject)
                self.videos.removeAll { $0.id == subject }
            } else if kind == "Comment" {
                self.comments.removeAll { $0.id == subject }
            }
        }) { api, me in
            let data = try await api.call("rest/v1/reports", method: "POST", query: ["on_conflict": "actor,subject,kind"],
                                          json: ["id": UUID().wire, "actor": me.wire, "kind": kind, "subject": subject.wire, "reason": reason],
                                          headers: ["Prefer": "resolution=ignore-duplicates,return=representation"])
            receipt = try KiliAPI.decode([ReportRecord].self, data).first
            if receipt == nil {
                let existing: [ReportRecord] = try await api.rows("reports", ["actor": "eq." + me.wire,
                    "kind": "eq." + kind, "subject": "eq." + subject.wire])
                guard let active = existing.first else { throw KiliFailure("Refresh your reports and try again.") }
                receipt = active
            }
        }
        notice("Report received", "Your report is on file.")
    }

    func withdrawReport(_ report: ReportRecord) async throws {
        var withdrawnAt: Date?
        try await mutate("report" + report.kind + report.subject.wire, onSaved: { _ in
            if let index = self.reports.firstIndex(where: { $0.id == report.id }) {
                self.reports[index].withdrawn_at = withdrawnAt
            }
        }) { api, _ in
            let data = try await api.call("rest/v1/rpc/withdraw_report", method: "POST", json: ["p_report": report.id.wire])
            withdrawnAt = try KiliAPI.decode(Date.self, data)
        }
        notice("Report withdrawn", "Your report history has been updated.")
    }
    func send(to person:UUID,text:String,video:UUID? = nil,id:UUID = UUID()) async throws {
        try await mutate("send"+person.wire) { api,me in
            let existing: [ChatMessage] = try await api.rows("messages",["id":"eq."+id.wire,"actor":"eq."+me.wire])
            if !existing.isEmpty { return }
            var values: [String:Any] = ["id":id.wire,"actor":me.wire,"person":person.wire,"body":text]
            if let video { values["video"] = video.wire }
            try await api.add("messages",values)
        }
    }
    func inboxThreads(matching search: String = "") -> [InboxThread] {
        guard let me = userID else { return [] }
        var threads: [UUID: InboxThread] = [:]
        let matchingNames = search.isEmpty ? Set<UUID>() : Set(profiles.filter { $0.name.localizedCaseInsensitiveContains(search) }.map(\.id))
        for message in messages where message.actor == me || message.person == me {
            let peer = message.actor == me ? message.person : message.actor
            let key = peer.uuidString
            if let cutoff = inboxPreferences.hiddenThrough[key], message.created_at.timeIntervalSince1970 <= cutoff { continue }
            var thread = threads[peer] ?? InboxThread(id: peer, latest: message, pinned: inboxPreferences.pinned.contains(key),
                                                      markedUnread: inboxPreferences.markedUnread.contains(key))
            if message.isNewer(than: thread.latest) { thread.latest = message }
            if message.person == me && message.read_at == nil { thread.unreadCount += 1 }
            if !search.isEmpty, !matchingNames.contains(peer), message.preview.localizedCaseInsensitiveContains(search),
               thread.matchingMessage.map({ message.isNewer(than: $0) }) ?? true {
                thread.matchingMessage = message
            }
            threads[peer] = thread
        }
        return threads.values.filter {
            search.isEmpty || matchingNames.contains($0.id) || $0.matchingMessage != nil
        }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.previewMessage.created_at != $1.previewMessage.created_at { return $0.previewMessage.created_at > $1.previewMessage.created_at }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func updateInboxPreferences(_ change: (inout InboxPreferences) -> Void) {
        guard let account = userID else { return }
        var updated = inboxPreferences
        change(&updated)
        updated.save(for: account)
        inboxPreferences = updated
    }

    func setPinned(_ pinned: Bool, for peer: UUID) {
        updateInboxPreferences {
            if pinned { $0.pinned.insert(peer.uuidString) } else { $0.pinned.remove(peer.uuidString) }
        }
    }

    func markUnread(from peer: UUID) {
        updateInboxPreferences { $0.markedUnread.insert(peer.uuidString) }
    }

    func deleteFromInbox(_ thread: InboxThread) {
        let key = thread.id.uuidString
        updateInboxPreferences {
            $0.hiddenThrough[key] = max($0.hiddenThrough[key] ?? 0, thread.latest.created_at.timeIntervalSince1970)
            $0.pinned.remove(key)
            $0.markedUnread.remove(key)
        }
    }

    func markRead(from actor: UUID) async throws {
        let me = try identity()
        let owner = generation
        if inboxPreferences.markedUnread.contains(actor.uuidString) {
            updateInboxPreferences { $0.markedUnread.remove(actor.uuidString) }
        }
        let ids = messages.filter { $0.actor == actor && $0.person == me && $0.read_at == nil }.map(\.id)
        guard !ids.isEmpty else { return }
        let api = try client()
        let readAt = Date()
        let timestamp = ISO8601DateFormatter().string(from: readAt)
        // Limit receipts to messages present when the conversation was marked read.
        for start in stride(from: 0, to: ids.count, by: 80) {
            let batch = Set(ids[start..<min(start + 80, ids.count)])
            try Task.checkCancellation()
            guard owner == generation else { throw CancellationError() }
            try await api.change("messages", ["actor": "eq." + actor.wire, "person": "eq." + me.wire, "read_at": "is.null",
                                              "id": "in.(" + batch.map(\.wire).joined(separator: ",") + ")"], ["read_at": timestamp])
            guard owner == generation else { throw CancellationError() }
            latestInbox += 1
            var updated = messages
            for i in updated.indices where batch.contains(updated[i].id) && updated[i].read_at == nil { updated[i].read_at = readAt }
            messages = updated
        }
    }
    func submitSupport(_ body:String) async throws {
        try await client().add("support_requests",["actor":try identity().wire,"body":body])
    }

    func mediaURL(_ clip:Clip) async throws -> URL {
        if let bundle = clip.bundle, let url = Bundle.main.url(forResource:bundle,withExtension:"mp4") { return url }
        guard let path = clip.media else { throw KiliFailure("This video is unavailable.") }
        return try await imageURL(path)
    }
    func cachedPortrait(_ path: String) -> UIImage? {
        if path.hasPrefix("artwork/") {
            let name = String(path.dropFirst("artwork/".count))
            return UIImage(named: name + ".jpg")
        }
        return portraits.object(forKey: path as NSString)
    }

    func portrait(_ path: String) async throws -> UIImage {
        if let image = cachedPortrait(path) { return image }
        if let request = portraitRequests[path] { return try await request.value }

        let session = generation
        let request = Task<UIImage, Error> {
            defer { if generation == session { portraitRequests[path] = nil } }
            let url = try await imageURL(path)
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let original = UIImage(data: data) else {
                throw KiliFailure("The profile picture could not be loaded.")
            }
            let image = await original.byPreparingForDisplay() ?? original
            try Task.checkCancellation()
            guard session == generation else { throw CancellationError() }
            let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count
            portraits.setObject(image, forKey: path as NSString, cost: bytes)
            return image
        }
        portraitRequests[path] = request
        return try await request.value
    }

    func imageURL(_ path:String) async throws -> URL {
        if let (url,expires) = signedImages[path], expires > Date() { return url }
        let owner = generation
        let api = try client()
        let data = try await api.call("storage/v1/object/sign/kili-media/"+path,method:"POST",json:["expiresIn":1800])
        struct Signed:Decodable { let signedURL:String }
        let value = try KiliAPI.decode(Signed.self,data).signedURL
        let base = api.config.origin.appendingPathComponent("storage/v1").absoluteString
        guard value.hasPrefix("/object/sign/"), let url = URL(string:base+value) else { throw KiliFailure("The media link could not be opened.") }
        guard owner == generation else { throw CancellationError() }
        signedImages[path] = (url,Date().addingTimeInterval(1500))
        return url
    }
    private func cleanRetiredAvatars(_ api: KiliAPI, owner: UUID) async throws {
        struct RetiredImage: Decodable { let path: String }
        let response = try await api.call("rest/v1/rpc/kili_retired_avatars", method: "POST", json: [:])
        let paths = try KiliAPI.decode([RetiredImage].self, response).map(\.path)
        guard !paths.isEmpty, userID == owner else { return }
        for path in paths {
            portraitRequests[path]?.cancel()
            portraits.removeObject(forKey: path as NSString)
            signedImages[path] = nil
        }
        _ = try await api.call("storage/v1/object/kili-media", method: "DELETE", json: ["prefixes": paths])
        _ = try await api.call("rest/v1/rpc/kili_finish_avatar_cleanup", method: "POST", json: ["paths": paths])
    }

    func updateProfile(name:String,bio:String,avatar:Data?,removeAvatar:Bool) async throws {
        try await mutate("editProfile") { api,me in
            var values:[String:Any] = ["name":name,"bio":bio]
            if let avatar {
                let reservation = try await api.call("rest/v1/rpc/kili_reserve_avatar", method: "POST", json: [:])
                let path = try KiliAPI.decode(String.self, reservation)
                _ = try await api.call("storage/v1/object/kili-media/"+path,method:"POST",data:avatar,contentType:"image/jpeg")
                values["avatar"] = path
            } else if removeAvatar { values["avatar"] = NSNull() }
            try await api.change("profiles",["id":"eq."+me.wire],values)
            do { try await cleanRetiredAvatars(api, owner: me) }
            catch {
                if userID == me {
                    alert("Your profile was saved. Kili will retry picture cleanup when you next open your account.")
                }
            }
        }
    }
    func publish(file:URL,cover:Data,caption:String,category:String,shareable:Bool,id:UUID) async throws {
        try await mutate("publish"+id.wire) { api,me in
            let present: [Clip] = try await api.rows("videos",["id":"eq."+id.wire,"author":"eq."+me.wire])
            if !present.isEmpty { return }
            let base = me.wire + "/" + id.wire
            let movie = file.pathExtension.lowercased() == "mov"
            let media = base + (movie ? ".mov" : ".mp4")
            let poster = base + ".jpg"
            // Reuse immutable objects after an interrupted upload instead of overwriting them.
            for (path,type,url,bytes) in [(media,movie ? "video/quicktime" : "video/mp4",Optional(file),Optional<Data>.none),(poster,"image/jpeg",nil,Optional(cover))] {
                let existing = try await api.call("storage/v1/object/list/kili-media",method:"POST",json:["prefix":me.wire,"search":String(path.split(separator:"/").last!),"limit":10])
                let objects = try JSONSerialization.jsonObject(with:existing) as? [[String:Any]] ?? []
                if objects.contains(where:{ $0["name"] as? String == String(path.split(separator:"/").last!) }) { continue }
                _ = try await api.call("storage/v1/object/kili-media/"+path,method:"POST",data:bytes,file:url,contentType:type)
            }
            try await api.add("videos",["id":id.wire,"author":me.wire,"caption":caption,"category":category,"media":media,"cover":poster,"shareable":shareable])
        }
    }
    func deleteVideo(_ clip:Clip) async throws {
        try await mutate("delete"+clip.id.wire) { api,me in
            guard clip.author == me else { throw KiliFailure("Only the creator can delete this video.") }
            try await api.remove("videos",["id":"eq."+clip.id.wire,"author":"eq."+me.wire])
            let paths = [clip.media,clip.cover].compactMap { $0 }
            if !paths.isEmpty {
                do { _ = try await api.call("storage/v1/object/kili-media",method:"DELETE",json:["prefixes":paths]) }
                catch { alert("Your post was removed. Some private files are awaiting cleanup.") }
            }
        }
    }
    func walletRequest(_ body:[String:String]) async throws -> Data {
        _ = try identity()
        return try await client().call("functions/v1/wallet",method:"POST",json:body)
    }
    private func groqSharingKey(for account: UUID) -> String {
        "assistant.groqSharing.v1." + account.uuidString
    }

    var hasEnabledGroqChat: Bool {
        guard let userID else { return false }
        return UserDefaults.standard.bool(forKey: groqSharingKey(for: userID))
    }

    func enableGroqChatForSending() {
        guard let userID else { return }
        UserDefaults.standard.set(true, forKey: groqSharingKey(for: userID))
    }

    func assistant(text:String,requestID:UUID,sessionID:UUID) async throws -> AssistantReply {
        let owner = generation
        let data = try await client().call("functions/v1/assistant",method:"POST",json:["consent":"assistant-groq-1","text":text,"sessionID":sessionID.wire,"requestID":requestID.wire], timeout: 65)
        let answer = try KiliAPI.decode(AssistantReply.self,data)
        guard owner == generation else { throw CancellationError() }
        return answer
    }
    func assistantClock(action:String,sessionID:UUID) async throws -> Int {
        struct Clock:Decodable { let seconds:Int }
        let owner = generation
        let api = try client()
        let previous = assistantClockQueue
        let operation = Task {
            await previous?.value
            guard owner == generation else { throw CancellationError() }
            let data = try await api.call("functions/v1/assistant", method: "POST", json: ["action": action, "sessionID": sessionID.wire, "consent": "assistant-groq-1"])
            let value = try KiliAPI.decode(Clock.self, data).seconds
            guard owner == generation else { throw CancellationError() }
            seconds = value
            return value
        }
        assistantClockQueue = Task { _ = await operation.result }
        return try await operation.value
    }
    func refreshCalls() async throws {
        guard userID != nil else { calls = []; return }
        let owner = generation
        let from = ISO8601DateFormatter().string(from:Date().addingTimeInterval(-86400))
        let result:[CallRecord] = try await client().rows("calls",["created_at":"gt."+from,"order":"created_at.desc,id.asc"])
        if owner == generation { calls = result }
    }
    func startCall(id:UUID,to person:UUID,offer:String) async throws {
        try await client().add("calls",["id":id.wire,"actor":try identity().wire,"person":person.wire,"offer":offer])
        try await refreshCalls()
    }
    func answerCall(_ id:UUID,sdp:String) async throws {
        try await client().change("calls",["id":"eq."+id.wire,"ended":"eq.false","person":"eq." + (try identity()).wire],["answer":sdp])
        try await refreshCalls()
    }
    func endCall(_ id:UUID) async throws {
        try await client().change("calls",["id":"eq."+id.wire,"ended":"eq.false"],["ended":true])
        try await refreshCalls()
    }
}

