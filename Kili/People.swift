import SwiftUI
import PhotosUI
import ImageIO

private let orchid = Color(red: 0.42, green: 0.30, blue: 0.95)
private let pink = Color(red: 0.94, green: 0.38, blue: 0.77)

private struct SocialPill: View {
    let text: String
    var active = false
    var body: some View {
        Text(text).font(.caption.weight(.semibold))
            .foregroundStyle(active ? orchid : .white)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background {
                if active { Capsule().fill(Color(.systemGray6)) }
                else { Capsule().fill(LinearGradient(colors: [pink, orchid, .cyan], startPoint: .topTrailing, endPoint: .bottomLeading)) }
            }
            .frame(minHeight: 44)
    }
}

private struct SocialHeading: View {
    let text: String
    var body: some View {
        Text("/ " + text).font(.headline.bold().italic()).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SocialEmpty: View {
    let message: String
    var body: some View {
        Text(message).font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct BrandTitle: View {
    var style: Font.TextStyle = .largeTitle

    var body: some View {
        Text("Kili").font(.system(style, design: .rounded).weight(.heavy).italic())
            .foregroundStyle(LinearGradient(colors: [.blue, pink], startPoint: .leading, endPoint: .trailing))
    }
}

private struct InboxUpdates: ViewModifier {
    var enabled = true
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var phase
    @State private var lastFailure: String?

    func body(content: Content) -> some View {
        content.task(id: "\(model.userID?.uuidString ?? "")-\(phase == .active)") {
            guard enabled, let owner = model.userID, phase == .active else { return }
            while !Task.isCancelled && model.userID == owner {
                do {
                    try await model.refreshInbox()
                    try Task.checkCancellation()
                    lastFailure = nil
                } catch {
                    guard !Task.isCancelled, model.userID == owner else { return }
                    if lastFailure != error.localizedDescription {
                        lastFailure = error.localizedDescription
                        model.alert(error.localizedDescription)
                    }
                }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject private var model: KiliModel
    var body: some View {
        Group {
            if let id = model.userID { PersonView(id: id) }
            else {
                ZStack {
                    Backdrop()
                    VStack(spacing: 22) {
                        Image("ProfileOn").resizable().scaledToFit().frame(width: 70, height: 70)
                        Text("Your profile").font(.title.bold())
                        Button { _ = model.requireAccount() } label: { SocialPill(text: "Sign in") }
                        NavigationLink("Settings") { SettingsView() }
                    }
                }
            }
        }
    }
}

struct PersonView: View {
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @EnvironmentObject private var model: KiliModel
    @State private var showBlock = false
    @State private var report = false
    private var own: Bool { model.userID == id }
    private var person: Person? { model.person(id) }
    private var following: Bool { model.follows.contains { $0.actor == model.userID && $0.person == id } }
    private var blocked: Bool { model.blocks.contains { $0.actor == model.userID && $0.person == id } }
    private var mutual: Bool { model.friends.contains { $0.id == id } }
    private var works: [Clip] { model.videos.filter { $0.author == id } }
    private var requestSent: Bool { model.requests.contains { $0.actor == model.userID && $0.person == id } }
    var body: some View {
        ZStack {
            Backdrop()
            if let person {
                ProfilePortrait(path: person.coverPath) { phase in
                    if person.coverPath != nil, case .empty = phase {
                        ProgressView().accessibilityLabel("Loading profile")
                    } else {
                        GeometryReader { viewport in
                            GeometryReader { expanded in
                                let topExtension = max(0, expanded.size.height - viewport.size.height)
                                profileScroll(person, photo: phase.image, topExtension: topExtension)
                            }
                            .ignoresSafeArea(.container, edges: .top)
                        }
                    }
                }
                .toolbar {
                    if own {
                        let title = ToolbarItem(placement: .topBarLeading) {
                            BrandTitle(style: .title2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if #available(iOS 26, *) {
                            title.sharedBackgroundVisibility(.hidden)
                        } else {
                            title
                        }
                    } else {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                if !mutual && following && !requestSent && !blocked {
                                    Button("Request to connect") { model.perform { try await model.requestFriend(id) } }
                                }
                                if requestSent { Text("Request sent") }
                                if mutual {
                                    Button("Unfollow") { model.perform { try await model.unfollow(id) } }
                                }
                                Button("Report profile") { if model.requireAccount() { report = true } }
                                if blocked {
                                    Button("Unblock") { model.confirmUnblock(person) }
                                } else { Button("Block", role: .destructive) { if model.requireAccount() { showBlock = true } } }
                            } label: { AssetIcon("More", size: 24) }.accessibilityLabel("Profile actions")
                        }
                    }
                }
            } else {
                Color.clear.task(id: model.profiles.count) {
                    if !model.profiles.isEmpty { model.alert("This profile is unavailable.") }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .modifier(InboxUpdates(enabled: !own))
        .confirmationDialog("Block this person?", isPresented: $showBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { model.perform { try await model.block(id) { dismiss() } } }
        } message: { Text("You will stop following each other and can no longer message or call.") }
        .confirmationDialog("Report profile", isPresented: $report, titleVisibility: .visible) {
            ForEach(["Harassment", "Impersonation", "Spam", "Inappropriate content"], id: \.self) { reason in
                Button(reason) { model.perform {
                    try await model.report("Profile", subject: id, reason: reason)
                } }
            }
        }
    }

    private func profileScroll(_ person: Person, photo: Image?, topExtension: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    GeometryReader { box in
                        Group {
                            if let photo {
                                photo.resizable().scaledToFill()
                            } else {
                                ZStack {
                                    EllipticalGradient(colors: [.cyan.opacity(0.22), .clear],
                                                       center: .leading, endRadiusFraction: 0.85)
                                    EllipticalGradient(colors: [pink.opacity(0.20), .clear],
                                                       center: .trailing, endRadiusFraction: 0.75)
                                }
                            }
                        }
                        .frame(width: box.size.width, height: box.size.height).clipped()
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .black, location: 0.65), .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        }
                        .overlay {
                            if photo == nil {
                                Image("ProfileOn").resizable().scaledToFit().frame(width: 62, height: 62)
                                    .frame(width: 94, height: 94)
                                    .background(.white.opacity(0.62), in: Circle())
                                    .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1) }
                                    .shadow(color: orchid.opacity(0.10), radius: 14, y: 5)
                                    .offset(y: -18)
                            }
                        }
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                    }
                    HStack(alignment: .bottom, spacing: 12) {
                        if !own {
                            if person.coverPath == person.avatarPath {
                                AvatarFace(person: person, size: 71, image: photo)
                            } else {
                                PersonAvatar(person: person, size: 71)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(person.name).font(.title3.weight(.semibold))
                            HStack(spacing: 14) {
                                NavigationLink {
                                    RelationshipList(kind: .followers, owner: id)
                                } label: { Text("\(model.follows.filter { $0.person == id }.count) Followers") }
                                NavigationLink {
                                    RelationshipList(kind: .following, owner: id)
                                } label: { Text("\(model.follows.filter { $0.actor == id }.count) Following") }
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 2)
                        if own {
                            NavigationLink { EditPersonView(person: person) } label: { AssetIcon("Edit", size: 39) }
                                .accessibilityLabel("Edit profile")
                        } else if mutual {
                            NavigationLink { ChatView(peer: id) } label: { SocialPill(text: "Message") }
                        } else if !blocked {
                            Button {
                                guard model.requireAccount() else { return }
                                model.perform { try await model.toggleFollow(id) }
                            } label: { SocialPill(text: following ? "Following" : "+ Follow", active: following) }
                        }
                    }.padding(.horizontal, 17).padding(.bottom, 10)
                }.frame(height: (own ? 246 : 234) + topExtension)
                VStack(alignment: .leading, spacing: 16) {
                    if !person.bio.isEmpty { Text(person.bio).font(.subheadline).foregroundStyle(.secondary) }
                    if own {
                        VStack(alignment: .leading, spacing: 15) {
                            Image("ProfileShortcutHeading")
                                .resizable().frame(width: 90, height: 9)
                                .accessibilityLabel("Historical Posts").accessibilityAddTraits(.isHeader)
                            HStack(spacing: 0) {
                                NavigationLink { PersonalCollection(saved: true) } label: { shortcut("SavedArt", "My Timeline") }
                                Spacer(minLength: 0)
                                NavigationLink { PersonalCollection(saved: false) } label: { shortcut("PostsArt", "My Moments") }
                                Spacer(minLength: 0)
                                NavigationLink { SettingsView() } label: { shortcut("SettingsArt", "Settings") }
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 13)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 3)
                        NavigationLink { WalletView() } label: {
                            HStack {
                                AssetIcon("WalletStack", size: 61)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("MY WALLET").font(.headline.bold().italic())
                                    Text("\(model.coins) coins").font(.caption)
                                }
                                Spacer()
                                Text("View wallet  ›").font(.caption.weight(.semibold))
                            }.padding(.horizontal, 12).padding(.vertical, 3).foregroundStyle(.white)
                                .background(LinearGradient(colors: [.orange, pink, .purple], startPoint: .leading, endPoint: .trailing), in: Capsule())
                        }.accessibilityIdentifier("profile.wallet")
                    }
                    SocialHeading(text: "Posts")
                    if works.isEmpty { SocialEmpty(message: "No posts yet.") }
                    else { VideoGrid(clips: works, mode: .publicPosts) }
                }.padding(.horizontal, 17)
            }.padding(.bottom, 24)
        }
        .modifier(ProfileScrollEdge())
        .refreshable { do { try await model.refresh() } catch { model.alert(error.localizedDescription) } }
    }

    private func shortcut(_ asset: String, _ label: String) -> some View {
        Image(asset).renderingMode(.original).resizable()
            .frame(width: 70, height: 66.33)
            .accessibilityLabel(label)
    }
}

private struct ProfileScrollEdge: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

private struct PersonalCollection: View {
    let saved: Bool
    @EnvironmentObject private var model: KiliModel
    var body: some View {
        let ids = Set(model.bookmarks.filter { $0.actor == model.userID }.map(\.video))
        let clips = model.videos.filter { saved ? ids.contains($0.id) : $0.author == model.userID }
        ZStack {
            Backdrop()
            ScrollView {
                if clips.isEmpty { SocialEmpty(message: saved ? "Your saved posts appear here." : "Your posts appear here.").padding() }
                else { VideoGrid(clips: clips, mode: saved ? .saved : .mine).padding(16) }
            }
        }.navigationTitle(saved ? "Saved" : "My Posts").navigationBarTitleDisplayMode(.inline)
    }
}

private struct EditPersonView: View {
    let person: Person
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var bio: String
    @State private var pick: PhotosPickerItem?
    @State private var jpeg: Data?
    @State private var removed = false
    @State private var saving = false
    @State private var loadingImage = false

    init(person: Person) {
        self.person = person
        _name = State(initialValue: person.name)
        _bio = State(initialValue: person.bio)
    }

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(spacing: 14) {
                    TextField("Nickname", text: $name).textContentType(.nickname).padding().background(.white, in: RoundedRectangle(cornerRadius: 15))
                    TextField("Bio", text: $bio, axis: .vertical).lineLimit(3...6).padding().background(.white, in: RoundedRectangle(cornerRadius: 15))
                    VStack(spacing: 18) {
                        HStack {
                            Spacer()
                            if jpeg != nil || (!removed && person.avatar != nil) {
                                Button {
                                    pick = nil
                                    jpeg = nil
                                    removed = true
                                } label: { AssetIcon("RemovePink", size: 22).frame(width: 44, height: 44) }
                                    .accessibilityLabel("Remove profile photo")
                            }
                        }.frame(height: 44)
                        if let jpeg, let image = UIImage(data: jpeg) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 130, height: 130).clipShape(Circle())
                        } else if !removed && person.avatar != nil { PersonAvatar(person: person, size: 130) }
                        else { AssetIcon("PhotoArt", size: 128) }
                        if loadingImage { ProgressView() }
                        PhotosPicker(selection: $pick, matching: .images) {
                            Text("Upload picture").font(.subheadline.weight(.medium)).foregroundStyle(orchid)
                                .padding(.vertical, 9).padding(.horizontal, 23).overlay { Capsule().stroke(orchid) }
                        }
                    }.padding().padding(.bottom, 22).frame(maxWidth: .infinity)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    PrimaryButton(title: "Save") {
                        guard !saving, !loadingImage else { return }
                        let nickname = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard (1...65).contains(nickname.count), bio.count <= 500 else {
                            model.alert("Enter a nickname of up to 65 characters and a bio of up to 500 characters.")
                            return
                        }
                        saving = true
                        model.perform {
                            defer { saving = false }
                            try await model.updateProfile(name: nickname, bio: bio, avatar: jpeg, removeAvatar: removed)
                            dismiss()
                        }
                    }.padding(.top, 20).disabled(saving || loadingImage)
                }.padding(18)
            }
        }.navigationTitle("Edit profile").navigationBarTitleDisplayMode(.inline)
        .task(id: pick) {
            guard let choice = pick else { loadingImage = false; return }
            loadingImage = true
            defer { if pick == choice { loadingImage = false } }
            do {
                guard let data = try await choice.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let photo = CGImageSourceCreateThumbnailAtIndex(source, 0,
                        [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1200] as CFDictionary),
                      let result = UIImage(cgImage: photo).jpegData(compressionQuality: 0.85)
                else { throw KiliFailure("Choose a readable photo.") }
                try Task.checkCancellation()
                jpeg = result
                removed = false
            } catch is CancellationError {} catch { if !Task.isCancelled { model.alert(error.localizedDescription) } }
        }
    }
}

private enum PeopleListKind: String { case followers = "Followers", following = "Following", friends = "Friends", requests = "Friend requests", blocked = "Blocked accounts" }

struct BlockedListView: View {
    @EnvironmentObject private var model: KiliModel
    var body: some View {
        if let user = model.userID { RelationshipList(kind: .blocked, owner: user) }
        else { Text("Sign in to view blocked accounts.") }
    }
}

private struct RelationshipList: View {
    let kind: PeopleListKind
    let owner: UUID
    @EnvironmentObject private var model: KiliModel
    private var people: [Person] {
        let ids: [UUID]
        switch kind {
        case .friends: return model.friends
        case .requests: ids = model.requests.filter { $0.person == owner }.map(\.actor)
        case .following: ids = model.follows.filter { $0.actor == owner }.map(\.person)
        case .followers: ids = model.follows.filter { $0.person == owner }.map(\.actor)
        case .blocked: ids = model.blocks.filter { $0.actor == owner }.map(\.person)
        }
        return ids.compactMap { model.person($0) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                LazyVStack(spacing: 12) {
                    if people.isEmpty { SocialEmpty(message: emptyText) }
                    ForEach(people, id: \.id) { person in
                        HStack(spacing: 12) {
                            NavigationLink { PersonView(id: person.id) } label: {
                                PersonAvatar(person: person, size: 51)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(person.name).font(.headline).foregroundStyle(.primary)
                                    if !person.bio.isEmpty { Text(person.bio).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                            actions(person)
                        }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 14))
                        .contextMenu {
                            if kind == .blocked { Button("Unblock " + person.name) { model.confirmUnblock(person) } }
                        }
                    }
                }.padding(16)
            }.refreshable { do { try await model.refresh() } catch { model.alert(error.localizedDescription) } }
        }.navigationTitle(kind.rawValue).navigationBarTitleDisplayMode(.inline)
    }

    private var emptyText: String {
        switch kind {
        case .friends: return "Friends appear here when you follow each other."
        case .requests: return "No new requests."
        case .following: return "No accounts followed yet."
        case .followers: return "No followers yet."
        case .blocked: return "No blocked accounts."
        }
    }
    @ViewBuilder private func actions(_ person: Person) -> some View {
        switch kind {
        case .friends:
            NavigationLink { ChatView(peer: person.id) } label: { SocialPill(text: "Chat") }
        case .blocked:
            Button { model.confirmUnblock(person) } label: {
                AssetIcon("Unblock", size: 40).frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Unblock " + person.name)
        case .requests:
            Menu {
                Button("Accept and follow back") { model.perform { try await model.resolveRequest(person.id, accept: true) } }
                Button("Dismiss") { model.perform { try await model.resolveRequest(person.id, accept: false) } }
            } label: { SocialPill(text: "Respond") }
        case .followers, .following:
            if person.id != model.userID {
                let follows = model.follows.contains { $0.actor == model.userID && $0.person == person.id }
                Button {
                    guard model.requireAccount() else { return }
                    model.perform { try await model.toggleFollow(person.id) }
                } label: {
                    if kind == .followers && !follows { AssetIcon("PersonAdd", size: 43).frame(minHeight: 44) }
                    else { SocialPill(text: follows ? "Following" : "Follow", active: follows) }
                }.accessibilityLabel(follows ? "Unfollow " + person.name : "Follow " + person.name)
            }
        }
    }
}

private struct InboxWelcomeCard: View {
    let onDiscover: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            AssetIcon("BrandMark", size: 76)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            Text("Welcome to Messages")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Follow someone you’d like to chat with. When they follow you back, you can say hello here.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Discover people", action: onDiscover)
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 24))
    }
}

struct MessagesView: View {
    let onDiscover: () -> Void
    @EnvironmentObject private var model: KiliModel
    @State private var search = ""
    @State private var searching = false
    @State private var showingFriends = false
    @State private var showingRequests = false
    @State private var expandedPeer: UUID?
    @State private var chatPeer: UUID?
    @State private var confirmedMark = false
    @FocusState private var searchFocused: Bool
    private var friends: [Person] { model.friends.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) } }
    private var hasRequests: Bool { model.requests.contains { $0.person == model.userID } }

    var body: some View {
        ZStack {
            Backdrop()
            if model.userID != nil {
                let recentThreads = model.inboxThreads(matching: search)
                List {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            BrandTitle()
                            Spacer()
                            Button("Friends") { showingFriends = true }
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                            Button {
                                searching.toggle()
                                if !searching { search = "" }
                                searchFocused = searching
                            } label: { AssetIcon("Search", size: 23).frame(width: 44, height: 44) }.accessibilityLabel("Search conversations")
                            Button { showingRequests = true } label: {
                                AssetIcon("Requests", size: 30).frame(width: 44, height: 44).overlay(alignment: .topTrailing) {
                                    if hasRequests { Circle().fill(.red).frame(width: 8, height: 8).padding(5) }
                                }
                            }.accessibilityLabel(hasRequests ? "New friend requests" : "Friend requests")
                        }
                        if searching {
                            TextField("Search friends and chats", text: $search).focused($searchFocused)
                                .submitLabel(.search).textFieldStyle(.roundedBorder)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(.init(top: 0, leading: 17, bottom: 8, trailing: 17))

                    if !model.hasLoadedInbox {
                        ProgressView().frame(maxWidth: .infinity).padding()
                            .listRowSeparator(.hidden).listRowBackground(Color.clear)
                    } else if search.isEmpty && friends.isEmpty && recentThreads.isEmpty {
                        InboxWelcomeCard(onDiscover: onDiscover)
                            .listRowInsets(.init(top: 8, leading: 17, bottom: 12, trailing: 17))
                            .listRowSeparator(.hidden).listRowBackground(Color.clear)
                    } else {
                        conversationRows(friends: friends, threads: recentThreads)
                    }
                }.listStyle(.plain).scrollContentBackground(.hidden).listRowSeparator(.hidden)
                    .refreshable { do { try await model.refresh() } catch { model.alert(error.localizedDescription) } }
            } else {
                VStack(spacing: 15) {
                    AssetIcon("MessagesOn", size: 64)
                    Text("Messages").font(.title.bold())
                    Button { _ = model.requireAccount() } label: { SocialPill(text: "Sign in") }
                }
            }
        }
        .modifier(InboxUpdates())
        .onChange(of: search) { expandedPeer = nil }
        .onDisappear { expandedPeer = nil }
        .navigationDestination(item: $chatPeer) { ChatView(peer: $0) }
        .navigationDestination(isPresented: $showingFriends) {
            if let owner = model.userID { RelationshipList(kind: .friends, owner: owner) }
        }
        .navigationDestination(isPresented: $showingRequests) {
            if let owner = model.userID { RelationshipList(kind: .requests, owner: owner) }
        }
        .confirmationDialog("Mark all chats as read?", isPresented: $confirmedMark, titleVisibility: .visible) {
            Button("Mark all as read") {
                let account = model.userID
                let peers = model.inboxThreads().filter { $0.badgeCount > 0 }.map(\.id)
                model.perform {
                    for peer in peers {
                        guard model.userID == account else { return }
                        try await model.markRead(from: peer)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func conversationRows(friends: [Person], threads: [InboxThread]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SocialHeading(text: "My friends")
                .accessibilityAddTraits(.isHeader)
            if friends.isEmpty { SocialEmpty(message: search.isEmpty ? "Follow each other to become friends." : "No matching friends.") }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 15) {
                        ForEach(friends, id: \.id) { friend in
                            NavigationLink { ChatView(peer: friend.id) } label: {
                                VStack(spacing: 6) {
                                    PersonAvatar(person: friend, size: 55).overlay { Circle().stroke(orchid, lineWidth: 1.5) }
                                    Text(friend.name).font(.caption).lineLimit(1).frame(width: 68)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(2)
                }
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 0, leading: 17, bottom: 7, trailing: 17))
        HStack {
            SocialHeading(text: "Recent chats")
            Button { confirmedMark = true } label: { AssetIcon("Brush", size: 22).frame(width: 44, height: 44) }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark all chats as read")
        }.listRowBackground(Color.clear).listRowInsets(.init(top: 0, leading: 17, bottom: 0, trailing: 17))
        if threads.isEmpty {
            SocialEmpty(message: search.isEmpty ? "Your conversations appear here." : "No matching chats.")
                .listRowBackground(Color.clear)
        }
        ForEach(threads) { thread in
            RecentChatRow(thread: thread, expandedPeer: $expandedPeer) { chatPeer = thread.id }
                .listRowBackground(Color.clear)
                .listRowInsets(.init(top: 4, leading: 17, bottom: 4, trailing: 8))
        }
    }
}

private struct RecentChatRow: View {
    let thread: InboxThread
    @Binding var expandedPeer: UUID?
    let openChat: () -> Void

    @EnvironmentObject private var model: KiliModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Panel: Hashable { case conversation, actions }
    @State private var panel: Panel? = .conversation
    @ScaledMetric(relativeTo: .subheadline) private var preferredActionsWidth: CGFloat = 248
    private var isExpanded: Bool { expandedPeer == thread.id }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    conversation
                    Button {
                        setExpanded(!isExpanded)
                    } label: {
                        Image(systemName: isExpanded ? "chevron.left" : "chevron.right")
                            .font(.body.weight(.semibold)).foregroundStyle(.tertiary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(isExpanded ? "Hide conversation actions" : "Show conversation actions")
                    .accessibilityIdentifier("conversationActions." + thread.id.wire)
                }
                .containerRelativeFrame(.horizontal)
                .id(Panel.conversation)

                actions
                    .containerRelativeFrame(.horizontal) { width, _ in min(preferredActionsWidth, max(0, width - 44)) }
                    .id(Panel.actions)
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $panel, anchor: .trailing)
        .buttonStyle(.plain)
        .onChange(of: panel) { _, current in
            if current == .actions { expandedPeer = thread.id }
            else if current == .conversation && isExpanded { expandedPeer = nil }
        }
        .onChange(of: isExpanded) { _, expanded in
            let target: Panel = expanded ? .actions : .conversation
            if panel != target {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { panel = target }
            }
        }
    }

    private var conversation: some View {
        let person = model.person(thread.id)
        let latest = thread.previewMessage
        let count = thread.unreadCount
        return Button {
            expandedPeer = nil
            openChat()
        } label: {
            HStack(spacing: 12) {
                PersonAvatar(person: person, size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(person?.name ?? "Member").font(.headline).lineLimit(1)
                        if thread.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
                    }
                    Text(latest.preview).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text(latest.created_at, style: .time).font(.caption2).foregroundStyle(.secondary)
                    if count > 0 {
                        Text("\(count)").font(.caption2.bold()).padding(4).foregroundStyle(.white).background(.red, in: Capsule())
                    } else if thread.markedUnread {
                        Circle().fill(.red).frame(width: 9, height: 9).accessibilityLabel("Unread")
                    }
                }
            }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("conversation." + thread.id.wire)
    }

    @ViewBuilder
    private var actions: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 0) { actionButtons }
        } else {
            actionButtons
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            action(thread.pinned ? "Unpin" : "Pin", ink: Color(red: 0.45, green: 0.26, blue: 0.12)) {
                model.setPinned(!thread.pinned, for: thread.id)
            }
            action(thread.badgeCount > 0 ? "Read" : "Unread", ink: Color(red: 0.17, green: 0.31, blue: 0.56)) {
                if thread.badgeCount > 0 { model.perform { try await model.markRead(from: thread.id) } }
                else { model.markUnread(from: thread.id) }
            }
            action("Delete", ink: Color(red: 0.61, green: 0.15, blue: 0.27)) { model.deleteFromInbox(thread) }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func action(_ title: String, ink: Color, perform: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let label = Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(4)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
            .contentShape(shape)
        let control = Group {
            if isExpanded {
                Button {
                    setExpanded(false)
                    perform()
                } label: { label }
                .accessibilityShowsLargeContentViewer { Text(title) }
            } else {
                label.accessibilityHidden(true)
            }
        }
        .background {
            shape.fill(LinearGradient(colors: [.white.opacity(0.43), .clear, ink.opacity(0.10)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        if #available(iOS 26, *) {
            control.glassEffect(.regular.tint(ink.opacity(0.10)).interactive(isExpanded), in: shape)
        } else {
            control.background(.thinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), ink.opacity(0.20)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                        .allowsHitTesting(false)
                }
        }
    }

    private func setExpanded(_ expanded: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            if expanded { expandedPeer = thread.id }
            else if isExpanded { expandedPeer = nil }
        }
    }
}

struct ChatView: View {
    @Environment(\.dismiss) private var dismiss
    let peer: UUID
    @EnvironmentObject private var model: KiliModel
    @State private var input = ""
    @State private var draftID = UUID()
    @State private var sending = false
    @State private var block = false
    @State private var reportMessage: UUID?
    @State private var reportProfile = false
    private var mutual: Bool { model.friends.contains { $0.id == peer } }
    private var rows: [ChatMessage] {
        guard let me = model.userID else { return [] }
        return model.messages.filter { ($0.actor == me && $0.person == peer) || ($0.actor == peer && $0.person == me) }.sorted { $0.created_at < $1.created_at }
    }
    var body: some View {
        ZStack {
            Backdrop()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if rows.isEmpty { SocialEmpty(message: mutual ? "Start the conversation." : "No messages.") }
                        ForEach(rows, id: \.id) { message in
                            let mine = message.actor == model.userID
                            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                                if let video = message.video, let clip = model.videos.first(where: { $0.id == video }) {
                                    NavigationLink { ClipDetail(id: video) } label: {
                                        HStack { AssetIcon("Play", size: 28); Text(clip.caption).lineLimit(3) }
                                            .padding(13).foregroundStyle(mine ? .white : .primary)
                                            .background(mine ? orchid : .white, in: RoundedRectangle(cornerRadius: 16))
                                    }
                                } else if message.body.isEmpty || message.video != nil {
                                    Button {
                                        model.alert("This shared post is no longer available.")
                                    } label: {
                                        HStack { AssetIcon("GridPlay", size: 26); Text("Shared post") }
                                            .padding(13).foregroundStyle(mine ? .white : .primary)
                                            .background(mine ? orchid : .white, in: RoundedRectangle(cornerRadius: 16))
                                    }
                                } else {
                                    Text(message.body)
                                        .padding(13).foregroundStyle(mine ? .white : .primary)
                                        .background(mine ? orchid : .white, in: RoundedRectangle(cornerRadius: 16))
                                }
                                Text(message.created_at, style: .time).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(mine ? .leading : .trailing, 34)
                            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
                            .contextMenu { if !mine { Button("Report message") { reportMessage = message.id } } }
                            .id(message.id)
                        }
                    }.padding(16)
                }
                .onChange(of: rows.last?.id, initial: true) { _, id in
                    if let id { scroll.scrollTo(id, anchor: .bottom) }
                }
            }
        }.safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                AssetIcon("Paper", size: 21).accessibilityHidden(true)
                TextField("Say something…", text: $input, axis: .vertical).lineLimit(1...4)
                Button(action: send) { AssetIcon("SendArrow", size: 36).frame(minWidth: 44, minHeight: 44) }
                    .disabled(sending).accessibilityLabel("Send message")
            }
            .padding(.leading, 10).padding(.trailing, 2).background(.thinMaterial, in: Capsule())
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .navigationTitle(model.person(peer)?.name ?? "Conversation").navigationBarTitleDisplayMode(.inline)
        .onChange(of: input) { _, _ in draftID = UUID() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 0) {
                    callButton(.voice)
                    callButton(.video)
                    Menu {
                        NavigationLink("View profile") { PersonView(id: peer) }
                        Button("Report profile") { reportProfile = true }
                        Button("Block", role: .destructive) { block = true }
                    } label: {
                        AssetIcon("More", size: 24)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("Conversation actions")
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .modifier(InboxUpdates())
        .task(id: rows.last(where: { $0.actor == peer && $0.read_at == nil })?.id) {
            do { try await model.markRead(from: peer) }
            catch { if !Task.isCancelled { model.alert(error.localizedDescription) } }
        }
        .confirmationDialog("Block this person?", isPresented: $block, titleVisibility: .visible) {
            Button("Block", role: .destructive) { model.perform { try await model.block(peer) { dismiss() } } }
        }
        .confirmationDialog("Report profile", isPresented: $reportProfile, titleVisibility: .visible) {
            ForEach(["Harassment", "Spam", "Impersonation"], id: \.self) { reason in
                Button(reason) { model.perform {
                    try await model.report("Profile", subject: peer, reason: reason)
                } }
            }
        }
        .confirmationDialog("Report message", isPresented: Binding(get: { reportMessage != nil }, set: { if !$0 { reportMessage = nil } }), titleVisibility: .visible, presenting: reportMessage) { id in
            ForEach(["Harassment", "Spam", "Inappropriate content"], id: \.self) { reason in
                Button(reason) { model.perform {
                    try await model.report("Message", subject: id, reason: reason)
                } }
            }
        }
    }

    private func callButton(_ mode: CallMode) -> some View {
        let isVideo = mode == .video
        return Button {
            CallRouter.shared.start(peer: peer, mode: mode, model: model)
        } label: {
            Image(systemName: isVideo ? "video.fill" : "phone.fill")
                .resizable().scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(KiliStyle.violet)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(isVideo ? "Video call" : "Voice call")
    }

    private func send() {
        guard !sending, model.requireAccount() else { return }
        guard mutual else { model.alert("Follow each other to send a message."); return }
        let message = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.count <= 4000 else { model.alert("Enter a message of up to 4,000 characters."); return }
        let draft = input
        let id = draftID
        sending = true
        model.perform {
            defer { sending = false }
            try await model.send(to: peer, text: message, id: id)
            if input == draft { input = "" }
        }
    }
}

