import AVKit
import PhotosUI
import SwiftUI

private let feedTopics = ["For You", "Lifestyle", "Inspiration", "Wellness"]
private let violet = Color(red: 0.41, green: 0.28, blue: 0.96)
private let roseBlue = LinearGradient(colors: [.cyan, violet, .pink], startPoint: .leading, endPoint: .trailing)

struct DiscoverView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var topic = "For You"
    @State private var creatorProfile: UUID?
    @State private var searching = false
    @State private var composing = false
    @State private var refreshing = false
    @State private var selection: UUID?
    @State private var feedOrder: [UUID] = []
    @State private var seen: Set<UUID> = []

    private var eligible: [Clip] {
        let filtered = model.videos.filter { topic == "For You" || $0.category == topic }
        guard !feedOrder.isEmpty else { return filtered }
        var byID = Dictionary(uniqueKeysWithValues: filtered.map { ($0.id, $0) })
        let ordered = feedOrder.compactMap { byID.removeValue(forKey: $0) }
        return ordered + filtered.filter { byID[$0.id] != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("Kili").font(.system(size: 29, weight: .heavy, design: .rounded).italic())
                    .foregroundStyle(roseBlue).accessibilityAddTraits(.isHeader)
                Spacer()
                feedButton("Search", label: "Search", size: 22) { searching = true }
                feedButton("Create", label: "Create post", size: 53) {
                    if model.requireAccount() { composing = true }
                }
            }
            .padding(.horizontal, 19)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(feedTopics, id: \.self) { item in
                        Button(item) {
                            if topic != item {
                                topic = item
                                selection = nil
                                feedOrder.removeAll()
                                seen.removeAll()
                            }
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(topic == item ? .white : .secondary)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(topic == item ? violet : Color.white.opacity(0.83), in: Capsule())
                        .frame(minHeight: 44)
                        .accessibilityAddTraits(topic == item ? [.isSelected] : [])
                    }
                }.padding(.horizontal, 19)
            }.scrollIndicators(.hidden)
            if !eligible.isEmpty {
                FilmPager(clips: eligible, obscured: searching || composing || creatorProfile != nil, selection: $selection, openProfile: { creatorProfile = $0 }, refresh: reload)
                    .id(topic)
                    .padding(.horizontal, 18).padding(.bottom, 9)
            } else {
                ScrollView {
                    Text("No videos in this channel yet.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 110)
                }.refreshable { await refresh() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { Backdrop() }
        .overlay(alignment: .top) { if refreshing { ProgressView().accessibilityLabel("Refreshing videos").padding(8).background(.regularMaterial, in: Capsule()) } }
        .onChange(of: selection) { _, current in
            if let current { seen.insert(current) }
        }
        .navigationDestination(item: $creatorProfile) { PersonView(id: $0) }
        .navigationDestination(isPresented: $searching) { DiscoverSearch() }
        .navigationDestination(isPresented: $composing) { PublishShortFilm() }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func reload() { Task { await refresh() } }
    private func refresh() async {
        guard !refreshing else { return }
        let requestedTopic = topic
        refreshing = true
        defer { refreshing = false }
        do {
            guard try await model.refreshFeed(), topic == requestedTopic else { return }
            let ids = eligible.map(\.id)
            guard let current = selection, let index = ids.firstIndex(of: current), ids.count > 1 else { return }
            let alternatives = Array(ids.dropFirst(index + 1)) + Array(ids.prefix(index))
            seen.formIntersection(ids)
            if alternatives.allSatisfy(seen.contains) { seen = [current] }
            let unseen = alternatives.filter { !seen.contains($0) }
            feedOrder = unseen + alternatives.filter(seen.contains) + [current]
            selection = feedOrder.first
        } catch { if !Task.isCancelled { model.alert(error.localizedDescription) } }
    }
}

private struct FilmPager: View {
    let clips: [Clip]
    let obscured: Bool
    @Binding var selection: UUID?
    let openProfile: (UUID) -> Void
    let refresh: () -> Void

    @State private var offset: CGFloat = 0
    @State private var transition: UUID?
    @State private var pairSide: CGFloat = 1
    @State private var vertical: Bool?
    @GestureState private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var index: Int { clips.firstIndex { $0.id == selection } ?? 0 }

    private func neighbor(_ step: Int) -> Int {
        (index + step + clips.count) % clips.count
    }

    private var window: [Clip] {
        guard clips.count > 2 else { return clips }
        return [clips[neighbor(-1)], clips[index], clips[neighbor(1)]]
    }

    private func position(of id: UUID) -> CGFloat {
        if id == clips[index].id { return 0 }
        if clips.count == 2 { return pairSide }
        return id == clips[neighbor(-1)].id ? -1 : 1
    }

    var body: some View {
        GeometryReader { geometry in
            let height = max(geometry.size.height, 1)
            ZStack {
                ForEach(window) { clip in
                    let position = position(of: clip.id)
                    FilmCard(clip: clip, obscured: obscured, active: position == 0, openProfile: openProfile)
                        .frame(width: geometry.size.width, height: height)
                        .allowsHitTesting(position == 0 && transition == nil)
                        .accessibilityHidden(position != 0)
                        .offset(y: position * height + offset)
                }
            }
            .frame(width: geometry.size.width, height: height)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(pan(height: height))
            .onChange(of: dragging) { _, value in
                if !value {
                    vertical = nil
                    if offset != 0 && transition == nil { settle(0, height: height) }
                }
            }
            .accessibilityAction(named: "Next video") { settle(1, height: height) }
            .accessibilityAction(named: "Previous video") { settle(-1, height: height) }
            .accessibilityAction(named: "Refresh videos") { refresh() }
        }
        .onAppear { if selection == nil { selection = clips.first?.id } }
        .onChange(of: clips.map(\.id)) { previous, ids in
            resetDrag()
            guard let selection, !ids.contains(selection), let removed = previous.firstIndex(of: selection) else { return }
            let available = Set(ids)
            self.selection = previous.dropFirst(removed + 1).first(where: available.contains)
                ?? previous.prefix(removed).last(where: available.contains) ?? ids.first
        }
        .onDisappear { resetDrag() }
    }

    private func pan(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard transition == nil else { return }
                let dy = value.translation.height
                if vertical == nil { vertical = abs(dy) > abs(value.translation.width) }
                guard vertical == true else { return }
                if clips.count == 2 { pairSide = dy > 0 ? -1 : 1 }
                offset = clips.count == 1 ? max(0, min(dy * 0.22, 44)) : max(-height, min(height, dy))
            }
            .onEnded { value in
                guard transition == nil, vertical == true else { return }
                let dy = value.translation.height
                let projected = value.predictedEndTranslation.height
                let passedDistance = abs(dy) >= height * 0.25
                let flicked = abs(dy) > 22 && dy * projected > 0 && abs(projected) > height * 0.45
                let step = passedDistance || flicked ? (dy < 0 ? 1 : -1) : 0
                let refreshPull = dy >= max(100, min(height * 0.38, 230))
                settle(refreshPull ? 0 : step, height: height, refreshAfter: refreshPull)
            }
    }

    private func settle(_ step: Int, height: CGFloat, refreshAfter: Bool = false) {
        guard transition == nil, !clips.isEmpty else { return }
        let direction = clips.count > 1 ? step : 0
        let target = clips[neighbor(direction)].id
        let ticket = UUID()
        if clips.count == 2 && direction != 0 { pairSide = CGFloat(direction) }
        transition = ticket
        withAnimation(.easeOut(duration: reduceMotion ? 0.10 : 0.23), completionCriteria: .removed) {
            offset = -CGFloat(direction) * height
        } completion: {
            guard transition == ticket else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                selection = target
                resetDrag()
            }
            if refreshAfter { refresh() }
        }
    }

    private func resetDrag() {
        transition = nil
        offset = 0
        vertical = nil
    }
}

enum GridMode { case saved, mine, publicPosts }

struct VideoGrid: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dynamicTypeSize) private var typeSize
    let clips: [Clip]
    let mode: GridMode
    @State private var deleting: Clip?

    private func title(for clip: Clip) -> String {
        let caption = clip.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard caption.isEmpty else { return caption }
        let date = clip.created_at.formatted(date: .abbreviated, time: .shortened)
        return "Untitled video · \(date) · \(clip.id.uuidString.prefix(8))"
    }

    var body: some View {
        if clips.isEmpty {
            Text(mode == .saved ? "Your saved videos will appear here." : "No posts yet.")
                .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 42)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 4) {
                ForEach(clips, id: \.id) { clip in
                    ZStack(alignment: .topTrailing) {
                        NavigationLink {
                            ClipDetail(id: clip.id)
                        } label: {
                            Color.black.aspectRatio(0.78, contentMode: .fit)
                                .overlay { ClipCover(clip: clip) }
                                .overlay { AssetIcon("GridPlay", size: 37) }
                                .overlay(alignment: .bottomLeading) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.person(clip.author)?.name ?? "Creator").font(.caption.weight(.semibold))
                                        Text(title(for: clip)).font(.caption2).lineLimit(2)
                                    }.foregroundStyle(.white).padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                                }.clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).accessibilityLabel("Play \(title(for: clip))")
                        if mode != .publicPosts {
                            feedButton("Remove", label: mode == .saved ? "Remove from Saved" : "Delete post", size: 26) {
                                if mode == .saved { model.perform { try await model.toggleSave(clip) } }
                                else { deleting = clip }
                            }.accessibilityIdentifier("video.remove.\(clip.id.uuidString)")
                        }
                    }
                }
            }
            .confirmationDialog("Delete this post?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { clip in
                Button("Delete post", role: .destructive) { model.perform { try await model.deleteVideo(clip) } }
                Button("Cancel", role: .cancel) {}
            } message: { clip in
                Text("“\(title(for: clip))” will be removed from Kili. This cannot be undone.")
            }
        }
    }
}

struct ClipDetail: View {
    @State private var creatorProfile: UUID?
    @State private var author: UUID?
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    var body: some View {
        Group {
            if let clip = model.videos.first(where: { $0.id == id }) {
                FilmCard(clip: clip, obscured: creatorProfile != nil, openProfile: { creatorProfile = $0 })
                    .onAppear { author = clip.author }.padding(.horizontal, 15).padding(.bottom, 8)
            } else {
                Color.clear.onAppear {
                    dismiss()
                    if !model.reportedVideos.contains(id), !model.blocks.contains(where: { $0.person == author }) {
                        model.alert("This post is no longer available.")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Backdrop() }
        .navigationDestination(item: $creatorProfile) { PersonView(id: $0) }
        .navigationTitle("Video").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

private struct ClipCover: View {
    @EnvironmentObject private var model: KiliModel
    let clip: Clip
    var reportErrors = true
    @State private var coverError: String?
    @State private var picture: UIImage?
    var body: some View {
        GeometryReader { proxy in
            Group {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else { Color.black.opacity(0.15) }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .task(id: clip.id) {
            coverError = nil
            picture = nil
            if let key = clip.bundle {
                picture = UIImage(named: key + ".jpg")
                return
            }
            guard let path = clip.cover else { return }
            do {
                let url = try await model.imageURL(path)
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let image = UIImage(data: data) else {
                    throw KiliFailure("The video cover could not be loaded. Reopen the post to try again.")
                }
                try Task.checkCancellation()
                picture = image
            }
            catch { if !Task.isCancelled { coverError = error.localizedDescription } }
        }
        .onChange(of: reportErrors ? coverError : nil) { _, message in
            if let message { model.alert(message); coverError = nil }
        }
    }
}

private enum FilmSheet: String, Identifiable {
    case comments, recipients, report
    var id: String { rawValue }
}

private struct FilmCard: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = ShortFilmPlayback()
    let clip: Clip
    let obscured: Bool
    var active = true
    let openProfile: (UUID) -> Void
    @State private var playbackError: String?
    @State private var sheet: FilmSheet?
    @State private var actions = false
    @State private var blocking = false
    @State private var posting = false
    @State private var revision = 0
    @State private var failed = false
    @State private var returnPosition = 0.0
    @State private var resumeOnReturn = true
    @AppStorage("Kili.VideoMuted") private var prefersMuted = false
    @State private var quickText = ""
    @State private var quickCommentID = UUID()
    @FocusState private var typing: Bool

    private var creator: Person? { model.person(clip.author) }
    private var likedBy: [Reaction] { model.likes.filter { $0.video == clip.id } }
    private var liked: Bool { likedBy.contains { $0.actor == model.userID } }
    private var saved: Bool { model.bookmarks.contains { $0.video == clip.id && $0.actor == model.userID } }
    private var following: Bool { model.follows.contains { $0.actor == model.userID && $0.person == clip.author } }
    private var discussion: [Remark] { model.comments.filter { $0.video == clip.id } }
    private var canPlay: Bool { active && scenePhase == .active && !obscured && sheet == nil && !actions && !blocking && !typing }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                ClipCover(clip: clip, reportErrors: active)
                if playback.ready { ShortFilmSurface(player: playback.player).allowsHitTesting(false) }
                LinearGradient(stops: [.init(color: .clear, location: 0.36), .init(color: .black.opacity(0.12), location: 0.57), .init(color: .black.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                if active {
                    if !playback.playing && !typing {
                        AssetIcon("Play", size: 43).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    VStack {
                        ZStack(alignment: .bottomLeading) {
                            Button {
                                if failed { revision += 1 } else { playback.toggle() }
                            } label: {
                                Color.clear.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(failed ? "Retry playback" : playback.playing ? "Pause video" : "Play video")
                                .accessibilityIdentifier("video.playback.\(clip.id.uuidString)")
                            if proxy.size.height > 300 || !typing { metadata }
                        }
                        transport
                        quickComposer
                    }.padding(12)
                    VStack(alignment: .trailing) {
                        Spacer(minLength: 0)
                        rail
                        Spacer(minLength: 0)
                    }.padding(.trailing, 9).padding(.bottom, proxy.size.height * 0.18)
                        .frame(maxWidth: .infinity, alignment: .trailing).allowsHitTesting(!typing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
        .task(id: "\(clip.id)-\(revision)") {
            failed = false
            playbackError = nil
            do {
                let url = try await model.mediaURL(clip)
                try Task.checkCancellation()
                playback.muted = prefersMuted
                playback.load(url, autoplay: resumeOnReturn, startingAt: returnPosition) { message in
                    failed = true
                    playbackError = message
                }
                playback.setVisible(canPlay)
            } catch { if !Task.isCancelled { failed = true; playbackError = error.localizedDescription } }
        }
        .onChange(of: active ? playbackError : nil) { _, message in
            if let message { model.alert(message); playbackError = nil }
        }
        .onChange(of: canPlay) { _, allowed in playback.setVisible(allowed) }
        .onChange(of: prefersMuted) { _, muted in playback.muted = muted }
        .onChange(of: quickText) { _, _ in quickCommentID = UUID() }
        .onDisappear {
            if playback.ready {
                returnPosition = playback.elapsed
                resumeOnReturn = playback.wantsPlayback
            }
            playback.clear()
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .comments: CommentSheet(clip: clip)
            case .recipients: ForwardSheet(clip: clip)
            case .report: ReportSheet(kind: "Video", subject: clip.id)
            }
        }
        .confirmationDialog("Post options", isPresented: $actions, titleVisibility: .visible) {
            Button(saved ? "Remove from Saved" : "Save") {
                if model.requireAccount() { model.perform { try await model.toggleSave(clip) } }
            }
            Button(clip.shareable ? "Download video" : "Download video (restricted)") {
                model.perform {
                    guard let actual = model.videos.first(where: { $0.id == clip.id }) else { throw KiliFailure("This post is no longer available.") }
                    guard actual.shareable else { throw KiliFailure("The creator turned off downloads for this video.") }
                    let url = try await model.mediaURL(actual)
                    try await saveFilmToPhotos(from: url)
                    model.notice("Video saved", "Find this video in Photos.")
                }
            }
            if clip.author != model.userID {
                Button("Report") { if model.requireAccount() { sheet = .report } }
                Button("Block creator", role: .destructive) { if model.requireAccount() { blocking = true } }
            }
            Button("Close", role: .cancel) {}
        }
        .confirmationDialog("Block this creator?", isPresented: $blocking, titleVisibility: .visible) {
            Button("Block", role: .destructive) { model.perform { try await model.block(clip.author) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button { openProfile(clip.author) } label: {
                    HStack(spacing: 7) {
                        PersonAvatar(person: creator, size: 38)
                        VStack(alignment: .leading) {
                            Text(creator?.name ?? "Creator").font(.subheadline.bold())
                            Text(clip.created_at, style: .relative).font(.caption2)
                        }
                    }
                }.buttonStyle(.plain).accessibilityIdentifier("video.creator")
                Spacer()
                if clip.author != model.userID {
                    Button(following ? "Following" : "+ Follow") {
                        if model.requireAccount() { model.perform { try await model.toggleFollow(clip.author) } }
                    }.font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(following ? Color.white.opacity(0.32) : violet, in: Capsule()).frame(minHeight: 44)
                }
            }
            if !clip.caption.isEmpty { Text(clip.caption).font(.callout).lineLimit(3) }
            if let first = likedBy.first, let person = model.person(first.actor) {
                HStack(spacing: 6) {
                    PersonAvatar(person: person, size: 20)
                    Text(likedBy.count == 1 ? "Liked by \(person.name)" : "Liked by \(person.name) and \(likedBy.count - 1) more")
                        .font(.caption).lineLimit(1)
                }
            }
        }.foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rail: some View {
        VStack(spacing: 2) {
            railAction(liked ? "Liked" : "Like", label: liked ? "Unlike" : "Like", count: likedBy.count) {
                if model.requireAccount() { model.perform { try await model.toggleLike(clip) } }
            }
            railAction("Comment", label: "Comments", count: discussion.count) { sheet = .comments }
            railAction("Forward", label: clip.shareable ? "Forward to a friend" : "Forward to a friend (restricted)", count: clip.shareable ? clip.share_count : nil) {
                if clip.shareable {
                    if model.requireAccount() { sheet = .recipients }
                } else {
                    model.alert("The creator turned off forwarding for this video.")
                }
            }.opacity(clip.shareable ? 1 : 0.65)
            railAction("Info", label: "Post options", count: nil) { actions = true }
        }.foregroundStyle(.white)
    }
    private var transport: some View {
        HStack(spacing: 6) {
            feedButton(prefersMuted ? "Mute" : "Sound", label: prefersMuted ? "Unmute" : "Mute", size: 18) { prefersMuted.toggle() }
            Slider(value: Binding(get: { min(playback.elapsed, max(1, playback.duration)) }, set: playback.seek), in: 0...max(1, playback.duration))
                .tint(.white).disabled(!playback.ready).accessibilityLabel("Playback position")
            Text("\(stamp(playback.elapsed))/\(stamp(playback.duration))").font(.caption2.monospacedDigit()).foregroundStyle(.white)
        }
    }
    private var quickComposer: some View {
        HStack(spacing: 6) {
            AssetIcon("Paper", size: 20)
            TextField("", text: $quickText, prompt: Text("Say something…").foregroundColor(.white.opacity(0.85)))
                .font(.subheadline).foregroundStyle(.white).focused($typing).submitLabel(.send).onSubmit(postComment)
            feedButton("SendArrow", label: "Send comment", size: 34, action: postComment).disabled(posting)
        }.padding(.leading, 12).padding(.trailing, 2).background(.white.opacity(0.32), in: Capsule())
    }
    private func postComment() {
        guard !posting, model.requireAccount() else { return }
        guard let text = validatedComment(quickText, model: model) else { return }
        posting = true
        let original = quickText
        let id = quickCommentID
        model.perform {
            defer { posting = false }
            try await model.comment(text, on: clip.id, id: id)
            if quickText == original { quickText = "" }
            typing = false
        }
    }
    private func stamp(_ seconds: Double) -> String {
        let value = Int(seconds)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}

@MainActor
private func validatedComment(_ draft: String, model: KiliModel) -> String? {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { model.alert("Enter a comment first."); return nil }
    guard text.unicodeScalars.count <= 2000 else {
        model.alert("Use 2,000 characters or fewer for a comment.")
        return nil
    }
    return text
}

@MainActor
private func railAction(_ art: String, label: String, count: Int?, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        VStack(spacing: 1) {
            AssetIcon(art, size: 36)
            if let count { Text(count.formatted(.number.notation(.compactName))).font(.caption2.monospacedDigit()) }
        }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(count.map { "\(label), \($0)" } ?? label)
}

@MainActor
private func feedButton(_ art: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(art).resizable().scaledToFit().frame(width: size, height: min(size, 35)).frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(label)
}


private struct DiscoverSearch: View {
    @EnvironmentObject private var model: KiliModel
    @State private var query = ""
    @FocusState private var focused: Bool
    private var normalized: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [Clip] {
        model.videos.filter {
            $0.caption.localizedCaseInsensitiveContains(normalized) ||
            (model.person($0.author)?.name.localizedCaseInsensitiveContains(normalized) ?? false)
        }
    }
    private var people: [Person] {
        model.profiles.filter { person in
            person.name.localizedCaseInsensitiveContains(normalized) &&
                !model.blocks.contains { $0.actor == model.userID && $0.person == person.id }
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    AssetIcon("Search", size: 19)
                    TextField("Search posts and people", text: $query).focused($focused).submitLabel(.search)
                }.padding(12).background(.white, in: Capsule())
                if !normalized.isEmpty {
                    if !people.isEmpty {
                        Text("People").font(.headline)
                        ForEach(people, id: \.id) { person in
                            NavigationLink { PersonView(id: person.id) } label: {
                                HStack {
                                    PersonAvatar(person: person, size: 44)
                                    VStack(alignment: .leading) {
                                        Text(person.name).font(.headline)
                                        Text(person.bio).font(.caption).lineLimit(1)
                                    }
                                    Spacer()
                                }.padding(10).background(.white, in: RoundedRectangle(cornerRadius: 16))
                            }.buttonStyle(.plain)
                        }
                    }
                    if !results.isEmpty {
                        Text("Posts").font(.headline)
                        VideoGrid(clips: results, mode: .publicPosts)
                    }
                    if people.isEmpty && results.isEmpty {
                        Text("No matches for “\(normalized)”.").foregroundStyle(.secondary)
                    }
                }
            }.padding()
        }.background { Backdrop() }.navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .onAppear { if query.isEmpty { focused = true } }
    }
}

private struct CommentSheet: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    @State private var text = ""
    @State private var commentID = UUID()
    @State private var submitting = false
    @State private var blockTarget: UUID?
    @State private var reported: UUID?
    private var rows: [Remark] { model.comments.filter { $0.video == clip.id }.sorted { $0.created_at < $1.created_at } }
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        if rows.isEmpty { Text("Be the first to comment.").foregroundStyle(.secondary).padding(.vertical, 28) }
                        ForEach(rows, id: \.id) { row in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    NavigationLink {
                                        PersonView(id: row.actor)
                                    } label: {
                                        HStack {
                                            PersonAvatar(person: model.person(row.actor), size: 34)
                                            VStack(alignment: .leading) {
                                                Text(model.person(row.actor)?.name ?? "Creator").font(.subheadline.bold())
                                                Text(row.created_at, style: .time).font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                    }.buttonStyle(.plain)
                                    Spacer()
                                    Menu {
                                        if row.actor == model.userID {
                                            Button("Delete comment", role: .destructive) { model.perform { try await model.deleteComment(row.id) } }
                                        } else {
                                            Button("Block author", role: .destructive) { if model.requireAccount() { blockTarget = row.actor } }
                                            Button("Report comment") { if model.requireAccount() { reported = row.id } }
                                        }
                                    } label: { AssetIcon("CommentInfo", size: 16).frame(width: 44, height: 44) }
                                    .accessibilityLabel("Comment options")
                                }
                                Text(row.body).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 15))
                        }
                    }.padding(.horizontal, 16)
                }
                HStack {
                    TextField("Add a comment…", text: $text, axis: .vertical).lineLimit(1...4)
                    Button("Send", action: submit).font(.subheadline.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 7).background(violet, in: Capsule()).disabled(submitting)
                }.padding(10).background(.white, in: RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 14)
            }.background { Backdrop() }
            .navigationTitle("Comments").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .confirmationDialog("Block this person?", isPresented: Binding(get: { blockTarget != nil }, set: { if !$0 { blockTarget = nil } }), titleVisibility: .visible, presenting: blockTarget) { target in
                Button("Block", role: .destructive) { model.perform { try await model.block(target) { dismiss() } } }
                Button("Cancel", role: .cancel) {}
            }
            .navigationDestination(item: $reported) { id in ReportSheet(kind: "Comment", subject: id) }
        }.presentationDetents([.fraction(0.52), .large]).presentationDragIndicator(.visible)
            .onChange(of: text) { _, _ in commentID = UUID() }
    }
    private func submit() {
        guard !submitting, model.requireAccount() else { return }
        guard let content = validatedComment(text, model: model) else { return }
        submitting = true
        let draft = text
        let id = commentID
        model.perform {
            defer { submitting = false }
            try await model.comment(content, on: clip.id, id: id)
            if text == draft { text = "" }
        }
    }
}

private struct ForwardSheet: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    @State private var sent: Set<UUID> = []
    @State private var sending: Set<UUID> = []
    @State private var messageIDs: [UUID: UUID] = [:]
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    if model.friends.isEmpty { Text("Follow each other to share videos in Messages.").font(.subheadline).foregroundStyle(.secondary).padding(22) }
                    ForEach(model.friends, id: \.id) { friend in
                        HStack {
                            PersonAvatar(person: friend, size: 46)
                            Text(friend.name).font(.subheadline.weight(.medium))
                            Spacer()
                            if sent.contains(friend.id) { Text("Sent").font(.caption.bold()).foregroundStyle(violet) }
                            else {
                                feedButton("ShareTo", label: "Send to \(friend.name)", size: 44) { forward(to: friend.id) }
                                    .disabled(sending.contains(friend.id))
                            }
                        }.padding(10).background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
                    }
                }.padding()
            }.background { Backdrop() }
            .navigationTitle("Send to a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
    private func forward(to friend: UUID) {
        guard !sending.contains(friend) && !sent.contains(friend) else { return }
        sending.insert(friend)
        let id = messageIDs[friend] ?? UUID()
        messageIDs[friend] = id
        model.perform {
            defer { sending.remove(friend) }
            guard model.videos.contains(where: { $0.id == clip.id && $0.shareable }) else { throw KiliFailure("Sharing is turned off for this post.") }
            try await model.send(to: friend, text: "", video: clip.id, id: id)
            sent.insert(friend)
        }
    }
}

struct ReportSheet: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let subject: UUID
    @State private var reason = ""
    @State private var details = ""
    @State private var sending = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Report \(kind.lowercased())").font(.title2.bold())
                    Spacer()
                    Button("Close") { dismiss() }
                }
                ForEach(["Spam", "Harassment", "Harmful content", "Other"], id: \.self) { item in
                    Button {
                        reason = item
                    } label: {
                        HStack {
                            Text(item)
                            Spacer()
                            Circle().fill(item == reason ? violet : Color.clear)
                                .overlay(Circle().stroke(violet.opacity(0.55))).frame(width: 17, height: 17)
                        }
                        .padding(13)
                        .frame(minHeight: 44)
                        .background(.white, in: RoundedRectangle(cornerRadius: 15))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(reason == item ? .isSelected : [])
                }
                TextField("Additional details (optional)", text: $details, axis: .vertical).lineLimit(2...5).padding(13)
                    .background(.white, in: RoundedRectangle(cornerRadius: 15))
                PrimaryButton(title: "Submit report") {
                    guard !sending else { return }
                    guard !reason.isEmpty else { model.alert("Choose a reason for the report."); return }
                    let content = details.isEmpty ? reason : "\(reason) — \(details)"
                    guard content.unicodeScalars.count <= 1000 else { model.alert("Use 1,000 characters or fewer for the report."); return }
                    sending = true
                    model.perform {
                        defer { sending = false }
                        try await model.report(kind, subject: subject, reason: content) { dismiss() }
                    }
                }.disabled(sending)
            }.padding(20)
        }.background { Backdrop() }.presentationDragIndicator(.visible)
    }
}

private struct PublishShortFilm: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    @State private var pick: PhotosPickerItem?
    @State private var file: PickedShortFilm?
    @State private var cover: Data?
    @State private var caption = ""
    @State private var category = "Lifestyle"
    @State private var shareable = true
    @State private var choosing = false
    @State private var uploading = false
    @State private var postID = UUID()
    @State private var showingPreview = false
    @StateObject private var draftFiles = DraftFilmFiles()
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 14) {
                    if let cover, let picture = UIImage(data: cover) {
                        Button { showingPreview = true } label: {
                            Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 220)
                                .overlay { AssetIcon("Play", size: 42) }
                        }.accessibilityLabel("Preview video")
                    } else {
                        Image("UploadArt").resizable().scaledToFit().frame(width: 128, height: 94)
                        Text("Choose a video to share.").font(.caption).foregroundStyle(.secondary)
                    }
                    PhotosPicker(selection: $pick, matching: .videos, preferredItemEncoding: .compatible) {
                        Text(file == nil ? "+  Choose video" : "Replace video").font(.subheadline.weight(.medium))
                            .padding(.vertical, 9).padding(.horizontal, 22).overlay(Capsule().stroke(.secondary.opacity(0.6)))
                    }.buttonStyle(.plain)
                    if choosing { ProgressView() }
                }.frame(maxWidth: .infinity).frame(minHeight: 252).padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 15))
                TextField("Add a caption…", text: $caption, axis: .vertical).lineLimit(3...9)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                    .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 15))
                HStack {
                    Text("Channel")
                    Spacer()
                    Picker("Channel", selection: $category) {
                        ForEach(Array(feedTopics.dropFirst()), id: \.self) { Text($0) }
                    }.tint(violet)
                }
                HStack(spacing: 12) {
                    Text("Allow forwarding and downloads").font(.subheadline)
                    Spacer()
                    Picker("Allow forwarding and downloads", selection: $shareable) {
                        Text("Yes").tag(true)
                        Text("No").tag(false)
                    }.pickerStyle(.segmented).frame(width: 100)
                }
                PrimaryButton(title: uploading ? "Posting…" : "Post", action: publish)
            }.padding(.horizontal, 19).padding(.vertical, 18).disabled(uploading)
        }
        .background { Backdrop() }
        .navigationTitle("Create post").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(uploading)
        .task(id: pick) {
            guard let selected = pick else { return }
            choosing = true
            var incoming: URL?
            do {
                guard let movie = try await selected.loadTransferable(type: PickedShortFilm.self) else { throw KiliFailure("This video could not be imported.") }
                incoming = movie.url
                let image = try await movie.cover()
                try Task.checkCancellation()
                guard pick == selected else { throw CancellationError() }
                draftFiles.replace(with: movie.url)
                file = movie
                cover = image
                postID = UUID()
                incoming = nil
            } catch { if !Task.isCancelled { model.alert(error.localizedDescription) } }
            if let incoming { try? FileManager.default.removeItem(at: incoming) }
            if pick == selected {
                choosing = false
                pick = nil
            }
        }
        .sheet(isPresented: $showingPreview) {
            if let url = file?.url { ImportPreview(url: url) }
        }
    }
    private func publish() {
        guard !uploading && !choosing else { return }
        guard let file, let cover else { model.alert("Choose a video first."); return }
        guard caption.unicodeScalars.count <= 3000 else { model.alert("Use 3,000 characters or fewer for the caption."); return }
        guard model.requireAccount() else { return }
        uploading = true
        let retainedFiles = draftFiles
        model.perform {
            defer { uploading = false }
            try await model.publish(file: file.url, cover: cover, caption: caption.trimmingCharacters(in: .whitespacesAndNewlines), category: category, shareable: shareable, id: postID)
            retainedFiles.replace(with: nil)
            dismiss()
        }
    }
}

private struct ImportPreview: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var playback = ShortFilmPlayback()
    let url: URL
    var body: some View {
        NavigationStack {
            VideoPlayer(player: playback.player)
                .navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
                .onAppear { playback.load(url, autoplay: true) { model.alert($0) } }
                .onDisappear { playback.clear() }
        }
    }
}


