import SwiftUI
import StoreKit
import OSLog

private enum HelperTopic: String, CaseIterable, Identifiable {
    case mood = "Mood Boost", sleep = "Sleep Tips", advice = "Life Advice", inspiration = "Inspiration"
    var id: Self { self }
    var details: (icon: String, subtitle: String, prompt: String) {
        switch self {
        case .mood: return ("Mood", "Lift your mood", "Help me take a small break after a busy day.")
        case .sleep: return ("Sleep", "Better sleep", "Help me plan a calmer evening routine.")
        case .advice: return ("Advice", "Live better", "How can I make my mornings easier?")
        case .inspiration: return ("Inspire", "Find motivation", "Give me an idea for a small creative project at home.")
        }
    }
}

private struct HelperCoverPlacement {
    let bounds: Anchor<CGRect>
    let artworkBand: ClosedRange<CGFloat>
}

private struct HelperCoverKey: PreferenceKey {
    static var defaultValue: HelperCoverPlacement? { nil }
    static func reduce(value: inout HelperCoverPlacement?, nextValue: () -> HelperCoverPlacement?) {
        if let placement = nextValue() { value = placement }
    }
}

private struct HelperHeader: View {
    var compact = false

    var body: some View {
        // The title, speech bubble and robot occupy this band of the original 390 × 844 artboard.
        let band: ClosedRange<CGFloat> = compact ? 52...232 : 38...252
        Color.clear
            .aspectRatio(390 / (band.upperBound - band.lowerBound), contentMode: .fit)
            .anchorPreference(key: HelperCoverKey.self, value: .bounds) {
                HelperCoverPlacement(bounds: $0, artworkBand: band)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("AI Life Helper. Your smart lifestyle buddy. How can I help you today?")
            .accessibilityAddTraits(.isImage)
    }
}

private struct HelperArtwork: ViewModifier {
    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(HelperCoverKey.self) { placement in
            GeometryReader { geometry in
                if let placement {
                    let header = geometry[placement.bounds]
                    Canvas { context, size in
                        let image = context.resolve(Image("HelperHeader"))
                        let band = placement.artworkBand
                        // Adjacent bands share the same source pixel at their boundary.
                        // Only the background above and below the lettering stretches to fit.
                        func draw(_ source: ClosedRange<CGFloat>, from top: CGFloat, to bottom: CGFloat) {
                            guard bottom > top, bottom > 0, top < size.height else { return }
                            let scale = (bottom - top) / (source.upperBound - source.lowerBound)
                            var layer = context
                            let clip = CGRect(x: 0, y: top, width: size.width, height: bottom - top)
                            layer.clip(to: Path(clip), style: FillStyle(antialiased: false))
                            layer.draw(image, in: CGRect(x: 0, y: top - source.lowerBound * scale,
                                                        width: size.width, height: 844 * scale))
                        }
                        draw(0...band.lowerBound, from: 0, to: header.minY)
                        draw(band, from: header.minY, to: header.maxY)
                        draw(band.upperBound...844, from: header.maxY, to: size.height)
                    }
                }
            }
            .ignoresSafeArea(.container)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct AssistantView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var opening = false
    @State private var chat: AssistantConversation?
    @State private var lastTopic: String?

    private var recentKey: String { "assistant.lastTopic." + (model.userID?.uuidString ?? "") }

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HelperHeader()
                        Text("What can I do for you?")
                            .font(.headline.italic()).padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(HelperTopic.allCases) { topic in
                                Button { begin(topic) } label: {
                                    VStack(spacing: 7) {
                                        AssetIcon(topic.details.icon, size: 43)
                                            .mask {
                                                EllipticalGradient(stops: [.init(color: .black, location: 0.8),
                                                                           .init(color: .clear, location: 1)],
                                                                   endRadiusFraction: 0.5)
                                            }
                                        Text(topic.rawValue).font(.subheadline.bold())
                                        Text(topic.details.subtitle).font(.caption)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 117)
                                    .background(.white.opacity(0.56), in: RoundedRectangle(cornerRadius: 22))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 18)
                        Spacer(minLength: 28)
                        PrimaryButton(title: lastTopic == nil ? "Try it now" : "Continue conversation") {
                            begin(HelperTopic(rawValue: lastTopic ?? ""))
                        }
                            .padding(.horizontal, 30).padding(.bottom, 18)
                        if let lastTopic, lastTopic != "General" {
                            Button("Open general chat") { begin(nil) }
                                .frame(maxWidth: .infinity).padding(.bottom, 12)
                        }
                    }
                    .frame(minHeight: geometry.size.height)
                }
            }
        }
        .modifier(HelperArtwork())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { lastTopic = UserDefaults.standard.string(forKey: recentKey) }
        .navigationDestination(isPresented: $opening) {
            if let chat { AssistantChatView(chat: chat) }
        }
    }

    private func begin(_ topic: HelperTopic?) {
        guard model.requireAccount() else { return }
        do {
            let name = topic?.rawValue ?? "General"
            chat = try model.conversation(topic: name, prompt: topic?.details.prompt ?? "")
            UserDefaults.standard.set(name, forKey: recentKey)
            lastTopic = name
            opening = true
        } catch { model.alert("Your conversation could not be opened. Unlock your iPhone and try again.") }
    }
}

private struct AssistantChatView: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var phase
    @ObservedObject var chat: AssistantConversation
    @State private var queuedSend = false
    private var messages: [HelperMessage] {
        if chat.sending, let pending = chat.record.pending { return chat.record.messages + [pending] }
        return chat.record.messages
    }
    @State private var session = UUID()
    @State private var seconds = 0
    @State private var leaseStarted: Date?
    @State private var visible = false
    @State private var activeLease = false
    @State private var starting = false
    @State private var warned = false
    @State private var lowTime = false
    @State private var showingPlans = false
    @State private var exchanging = false
    @FocusState private var composing: Bool
    @State private var clockTask: Task<Void, Never>?

    private var draft: Binding<String> {
        Binding(get: { chat.record.draft }, set: { value in
            do { try chat.edit(value) }
            catch { model.alert("Your draft could not be saved on this iPhone.") }
        })
    }

    var body: some View {
        ZStack {
            VStack(spacing: 5) {
                HelperHeader(compact: true)
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { time in
                        let elapsed = leaseStarted.map { Int(time.date.timeIntervalSince($0)) } ?? 0
                        let remaining = max(0,seconds - max(0,elapsed))
                        Text(String(format: "%02d:%02d:%02d", remaining / 3600, remaining % 3600 / 60, remaining % 60))
                            .font(.caption.monospacedDigit()).accessibilityLabel("Remaining time")
                            .accessibilityValue("\(remaining) seconds")
                    }
                    if let until = model.passUntil, until > .now {
                        Text("Day pass").font(.caption)
                    }
                    Spacer()
                    Button(showingPlans ? "Hide plans" : "Chat plans") {
                        setPlansVisible(!showingPlans)
                    }
                    .font(.subheadline.bold()).frame(minHeight: 44)
                    .disabled(chat.sending || exchanging)
                }.padding(.horizontal, 20)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            if showingPlans {
                                AssistantPlansView(exchanging: $exchanging) {
                                    showingPlans = false
                                    seconds = model.seconds
                                    warned = false
                                    startClock()
                                }
                                .padding(.horizontal, 16).id("chatPlans")
                            }
                            messageList
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: showingPlans) { _, open in
                        if open { proxy.scrollTo("chatPlans", anchor: .top) }
                        else if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                    .onChange(of: chat.record.messages.last?.id, initial: true) { _, _ in
                        if !showingPlans, let last = chat.record.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                Text("By sending, you agree to share your message and recent chat context with Groq.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
                HStack(spacing: 8) {
                    if chat.sending || queuedSend {
                        Text(verbatim: chat.record.draft)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField("Your message", text: draft, axis: .vertical)
                            .focused($composing).lineLimit(1...4)
                    }
                    Button(chat.canRetry && !chat.sending ? "Retry" : "Send") { send() }
                        .font(.subheadline.bold()).padding(.horizontal, 17).padding(.vertical, 9)
                        .foregroundStyle(.white).background(.indigo.gradient, in: Capsule())
                        .disabled(exchanging || chat.sending || queuedSend || chat.record.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.leading, 16).padding(5)
                .background(.white, in: Capsule()).padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
        .modifier(HelperArtwork())
        .navigationTitle(chat.topic == "General" ? "AI Helper" : chat.topic).navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .alert(seconds > 0 ? "Less than 10 minutes left" : "No assistant time left", isPresented: $lowTime) {
            Button("Not now", role: .cancel) {}
            Button("Choose a plan") { setPlansVisible(true) }
        } message: {
            Text(seconds > 0 ? "You can keep chatting or add more time here." : "Choose a chat plan to continue. Your draft is saved.")
        }
        .onAppear {
            visible = true
            seconds = model.seconds
            if seconds == 0 { showingPlans = true }
            else if !showingPlans { startClock() }
        }
        .onDisappear { visible = false; stopClock() }
        .onChange(of: phase) { _, phase in
            if phase == .active, visible, model.seconds > 0 { startClock() } else { stopClock() }
        }
    }

    private var messageList: some View {
        VStack(spacing: 12) {
            ForEach(messages) { message in
                VStack(alignment: message.mine ? .trailing : .leading, spacing: 3) {
                    AssistantMessageText(source: message.text, mine: message.mine)
                        .equatable()
                        .accessibilityIdentifier(message.mine ? "assistant.prompt" : "assistant.reply")
                        .padding(12)
                        .foregroundStyle(message.mine ? Color.primary : .white)
                        .background(message.mine ? Color.white : Color.indigo,
                                    in: RoundedRectangle(cornerRadius: 15))
                    Text(message.time, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
                .padding(message.mine ? .leading : .trailing, 36).id(message.id)
            }
            if chat.sending { ProgressView().accessibilityLabel("Waiting for a reply") }
        }.padding(16)
    }

    private func setPlansVisible(_ open: Bool) {
        composing = false
        showingPlans = open
        if open {
            stopClock()
        } else {
            seconds = model.seconds
            if seconds > 0 { startClock() }
        }
    }

    private func warnIfNeeded() {
        if seconds < 600 && !warned { warned = true; lowTime = true }
    }

    private func startClock() {
        guard model.hasEnabledGroqChat, !showingPlans, !starting, !activeLease, visible, phase == .active else { return }
        starting = true
        let id = UUID()
        session = id
        clockTask = Task { @MainActor in
            defer { if session == id { starting = false } }
            do {
                try Task.checkCancellation()
                let remaining = try await model.assistantClock(action: "start", sessionID: id)
                guard !Task.isCancelled, session == id, visible, phase == .active else {
                    return
                }
                seconds = remaining
                starting = false
                activeLease = true
                leaseStarted = .now
                if queuedSend {
                    queuedSend = false
                    send()
                }
                warnIfNeeded()
                while !Task.isCancelled && activeLease {
                    try await Task.sleep(for: .seconds(8))
                    let updated = try await model.assistantClock(action: "tick", sessionID: id)
                    guard !Task.isCancelled, session == id else { return }
                    seconds = updated
                    leaseStarted = .now
                    warnIfNeeded()
                    if updated == 0 { activeLease = false; leaseStarted = nil; lowTime = true }
                }
            } catch {
                guard !Task.isCancelled, session == id, visible else { return }
                stopClock()
                model.alert(error.localizedDescription)
            }
        }
    }

    private func stopClock() {
        let id = session
        session = UUID()
        clockTask?.cancel()
        clockTask = nil
        let shouldStop = starting || activeLease
        starting = false
        queuedSend = false
        leaseStarted = nil
        if shouldStop {
            activeLease = false
            Task { _ = try? await model.assistantClock(action: "stop", sessionID: id) }
        }
    }

    private func send() {
        guard !chat.sending, !queuedSend, visible, phase == .active else { return }
        guard chat.record.draft.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count <= 2000 else {
            model.alert("Keep your message within 2,000 characters.")
            return
        }
        guard seconds > 0 else { setPlansVisible(true); return }
        composing = false
        model.enableGroqChatForSending()
        if showingPlans { setPlansVisible(false) }
        guard activeLease else {
            queuedSend = true
            startClock()
            return
        }
        let turn: (message: HelperMessage, input: String)
        do { turn = try chat.beginSend() }
        catch { model.alert(error.localizedDescription); return }
        let id = session
        let account = model.userID
        model.perform {
            defer { chat.endSend() }
            do {
                let result = try await model.assistant(text: turn.input, requestID: turn.message.id, sessionID: id)
                guard model.userID == account else { return }
                try chat.finish(turn.message, reply: result.text)
            } catch {
                if session == id { stopClock() }
                if visible, model.userID == account { throw error }
            }
        }
    }
}

private struct AssistantPlansView: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var exchanging: Bool
    let onRedeemed: () -> Void

    private struct Catalog: Decodable {
        let timePlans: [AssistantTimeOffer]
        let aiReady: Bool
    }

    private struct Choice: Identifiable {
        let id = UUID()
        let owner: UUID
        let offer: AssistantTimeOffer
        let shortfall: Int
    }

    @State private var catalog: Catalog?
    @State private var loading = true
    @State private var choice: Choice?
    @State private var topUp: AssistantTimeOffer?
    @State private var buyingCoins = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Chat plans").font(.headline)
                Spacer()
                AssetIcon("Coin", size: 20)
                Text("\(model.coins.formatted()) coins").font(.subheadline)
            }
            if let catalog {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                    ForEach(catalog.timePlans, id: \.coins) { offer in
                        Button { select(offer) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(offer.duration).font(.subheadline.bold())
                                HStack(spacing: 4) {
                                    AssetIcon("Coin", size: 18)
                                    Text("\(offer.coins) coins").font(.caption.weight(.semibold))
                                }
                            }
                            .padding(12).frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain).disabled(exchanging)
                        .accessibilityIdentifier("chat.plan.\(offer.coins)")
                    }
                }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading chat plans")
            } else {
                Button("Reload plans") { Task { await load() } }
            }
        }
        .padding(14).background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 20))
        .task(id: model.userID) { await load() }
        .alert(item: $choice) { selection in
            if selection.shortfall > 0 {
                return Alert(title: Text("More coins needed"),
                             message: Text("You need \(selection.shortfall) more coins for \(selection.offer.duration)."),
                             primaryButton: .default(Text("Add coins")) {
                                 topUp = selection.offer
                                 buyingCoins = true
                             }, secondaryButton: .cancel())
            }
            return Alert(title: Text("Exchange coins for AI time?"),
                         message: Text(selection.offer.confirmation),
                         primaryButton: .default(Text("Confirm")) { exchange(selection.offer, owner: selection.owner) },
                         secondaryButton: .cancel())
        }
        .sheet(isPresented: $buyingCoins, onDismiss: {
            let pending = topUp
            topUp = nil
            if let pending, model.coins >= pending.coins { select(pending) }
        }) {
            NavigationStack {
                WalletView(addingCoins: true).toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { buyingCoins = false } }
                }
            }
        }
        .onChange(of: model.coins) { _, balance in
            if buyingCoins, let topUp, balance >= topUp.coins { buyingCoins = false }
        }
    }

    private func load() async {
        guard let owner = model.userID else { return }
        loading = true
        defer { loading = false }
        do {
            let data = try await model.walletRequest(["action": "offers"])
            let current = try JSONDecoder().decode(Catalog.self, from: data)
            guard !Task.isCancelled, model.userID == owner else { return }
            guard !current.timePlans.isEmpty else { throw KiliFailure("Chat plans are unavailable right now.") }
            try await model.refreshWallet()
            guard !Task.isCancelled, model.userID == owner else { return }
            catalog = current
        } catch {
            if !Task.isCancelled { model.walletNotice("Chat plans", error.localizedDescription, for: owner) }
        }
    }

    private func select(_ offer: AssistantTimeOffer) {
        guard let owner = model.userID, !exchanging else { return }
        guard catalog?.aiReady == true else {
            model.walletNotice("AI Helper unavailable", "Try again later to add chat time.", for: owner)
            return
        }
        let retry = UserDefaults.standard.string(forKey: exchangeKey(owner, offer)) != nil
        choice = Choice(owner: owner, offer: offer, shortfall: retry ? 0 : max(0, offer.coins - model.coins))
    }

    private func exchangeKey(_ owner: UUID, _ offer: AssistantTimeOffer) -> String {
        "assistant.exchange.\(owner.uuidString).\(offer.coins).\(offer.seconds)"
    }

    private func exchange(_ offer: AssistantTimeOffer, owner: UUID) {
        guard !exchanging, model.userID == owner else { return }
        exchanging = true
        Task { @MainActor in
            defer { exchanging = false }
            guard model.userID == owner else { return }
            let key = exchangeKey(owner, offer)
            let request = UserDefaults.standard.string(forKey: key) ?? UUID().uuidString
            UserDefaults.standard.set(request, forKey: key)
            struct Result: Decodable { let granted: Bool }
            do {
                let data = try await model.walletRequest(["action": "exchange", "requestID": request,
                                                          "coins": String(offer.coins), "seconds": String(offer.seconds)])
                guard try JSONDecoder().decode(Result.self, from: data).granted else {
                    throw KiliFailure("The time exchange could not be confirmed.")
                }
            } catch {
                model.walletNotice("Time exchange", error.localizedDescription, for: owner)
                return
            }
            guard model.userID == owner else { return }
            UserDefaults.standard.removeObject(forKey: key)
            do {
                try await model.refreshWallet()
            } catch {
                model.walletNotice("Time added", "Your plan is active. Reopen the plans to refresh your balance.", for: owner)
            }
            guard model.userID == owner else { return }
            onRedeemed()
        }
    }
}

struct WalletView: View {
    var addingCoins = false
    @EnvironmentObject private var model: KiliModel
    @ObservedObject private var purchases = KiliPurchases.shared
    @State private var selectedSlot: Int?
    @State private var checkout: Checkout?
    @State private var showingActivity = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Checkout {
        let owner: UUID
        let pack: CoinPack
        let price: String
    }

    private var availableSlots: [Int] {
        purchases.packs.filter { purchases.available($0) }.map(\.slot)
    }

    private var selectedCheckout: Checkout? {
        guard let owner = model.userID, let pack = purchases.packs.first(where: { $0.slot == selectedSlot }),
              purchases.available(pack), let price = purchases.price(pack) else { return nil }
        return Checkout(owner: owner, pack: pack, price: price)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                balanceCard
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)

                LazyVStack(spacing: 9) {
                    ForEach(purchases.packs) { pack in offerRow(pack) }
                    if !addingCoins {
                        Button("Recent activity") { showingActivity = true }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }

                }
                .padding(18)
                .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
            }
        }
        .background { Backdrop() }
        .safeAreaInset(edge: .bottom, spacing: 0) { buyBar }
        .refreshable { await reload() }
        .navigationTitle(addingCoins ? "Add coins" : "My wallet").navigationBarTitleDisplayMode(.inline)
        .task(id: model.userID) { await reload() }
        .onChange(of: availableSlots, initial: true) { _, slots in
            if let first = slots.first, !slots.contains(where: { $0 == selectedSlot }) { selectedSlot = first }
        }
        .sheet(isPresented: $showingActivity) { WalletActivityView() }
        .alert("Buy this coin pack?", isPresented: Binding(get: { checkout != nil }, set: { if !$0 { checkout = nil } }), presenting: checkout) { offer in
            Button("Cancel", role: .cancel) {}
            Button("Buy") {
                guard model.userID == offer.owner else { return }
                guard purchases.price(offer.pack) == offer.price else {
                    model.walletNotice("Price changed", "Select your coin pack again.", for: offer.owner)
                    return
                }
                purchases.buy(offer.pack)
            }
        } message: { offer in
            Text("\(offer.pack.coins.formatted()) coins for \(offer.price).")
        }

    }

    private func reload() async {
        guard let owner = model.userID else { return }
        async let catalog: Void = purchases.reload(model)
        do {
            #if DEBUG && targetEnvironment(simulator)
            try await purchases.reconcilePreviousPurchases(model)
            #endif
            try await model.refreshWallet()
        } catch { if !Task.isCancelled { model.walletNotice("Wallet", error.localizedDescription, for: owner) } }
        await catalog
    }

    private var balanceCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("My coins").font(.headline)
                Text(model.coins.formatted())
                    .font(.system(.largeTitle, design: .rounded, weight: .black))
                if let expiry = model.passUntil, expiry > .now {
                    Text("Chat pass ends \(expiry.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                }
                Text("Purchased coins never expire.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("wallet.balance")
            if !typeSize.isAccessibilitySize {
                Image("WalletStack").resizable().scaledToFit().frame(width: 100, height: 84)
                    .accessibilityHidden(true)
            }
        }
        .padding(20)
        .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 20))
    }

    private func offerRow(_ pack: CoinPack) -> some View {
        let price = purchases.price(pack)
        let hasOffer = purchases.eligible(pack)
        let available = purchases.available(pack)
        let isSelected = selectedSlot == pack.slot && hasOffer && (available || purchases.buying)
        let amount = "\(pack.coins.formatted()) coins"
        let reference = pack.price.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        let priceLabel = price ?? "US reference price \(reference)"
        let label: String?
        if !hasOffer { label = purchases.isLoading ? "Loading" : "Unavailable" }
        else if isSelected { label = "Selected" }
        else if purchases.buying { label = nil }
        else { label = available ? "Select" : "Pending" }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) :
            AnyLayout(HStackLayout(spacing: 12))
        return Button { selectedSlot = pack.slot } label: {
            layout {
                HStack(spacing: 12) {
                    AssetIcon("Coin", size: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(amount).font(.title3.weight(.bold))
                        Text(priceLabel).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let label {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background {
                            if isSelected || available { Image("Pill").resizable().accessibilityHidden(true) }
                            else { Capsule().fill(.quaternary) }
                        }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(KiliStyle.violet.opacity(0.07), in: RoundedRectangle(cornerRadius: 17))
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 17).strokeBorder(KiliStyle.violet, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!available)
        .accessibilityLabel(amount)
        .accessibilityValue([priceLabel, label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("wallet.pack.\(pack.slot)")
    }

    private var buyBar: some View {
        Button {
            if model.requireAccount() { checkout = selectedCheckout }
        } label: {
            HStack(spacing: 8) {
                if purchases.buying || purchases.isLoading { ProgressView().tint(.white) }
                Text(purchases.buying ? "Purchase in progress" : purchases.isLoading ? "Loading prices" : "Buy")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white).background(KiliStyle.gradient, in: Capsule())
        }
        .buttonStyle(.plain).disabled(selectedCheckout == nil)
        .opacity(selectedCheckout == nil && !purchases.buying && !purchases.isLoading ? 0.55 : 1)
        .accessibilityIdentifier("wallet.buy")
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(.white)
    }


}

private struct WalletActivityView: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [WalletActivityEntry]?
    @State private var activityRequest: UUID?

    var body: some View {
        NavigationStack {
            List {
                if let entries {
                    if entries.isEmpty { Text("No wallet activity yet").foregroundStyle(.secondary) }
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.coins > 0 ? "Coins added" : "AI Helper time")
                                Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(entry.coins.formatted(.number.sign(strategy: .always())))
                                .font(.headline.monospacedDigit())
                        }.accessibilityElement(children: .combine)
                    }
                } else if activityRequest != nil {
                    ProgressView("Loading activity")
                } else {
                    Button("Reload activity") { Task { await load() } }
                }
            }
            .navigationTitle("Recent activity").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: model.coins) { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        guard let owner = model.userID else { return }
        struct History: Decodable { let entries: [WalletActivityEntry] }
        let request = UUID()
        activityRequest = request
        defer { if activityRequest == request { activityRequest = nil } }
        do {
            let data = try await model.walletRequest(["action": "history"])
            let history = try KiliAPI.decode(History.self, data)
            if !Task.isCancelled && activityRequest == request && model.userID == owner { entries = history.entries }
        } catch {
            if !Task.isCancelled && activityRequest == request { model.walletNotice("Wallet activity", error.localizedDescription, for: owner) }
        }
    }
}

struct AssistantTimeOffer: Decodable {
    let coins: Int
    let seconds: Int
    let kind: String?
    var isDayPass: Bool { kind == "dayPass" }
    var confirmation: String {
        isDayPass ? "Spend \(coins) coins for 24 hours of unlimited chat? An active pass extends by 24 hours. Your metered time is saved." : "Spend \(coins) coins for \(duration) of AI Helper time?"
    }
    var duration: String {
        if isDayPass { return "24-hour unlimited chat" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

struct CoinPack: Identifiable, Decodable {
    let slot: Int
    let price: Decimal
    let coins: Int
    let productID: String
    var id: Int { slot }
}

@MainActor
final class KiliPurchases: NSObject, ObservableObject, SKProductsRequestDelegate, SKPaymentTransactionObserver {
    static let shared = KiliPurchases()
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Kili", category: "Wallet")

    private enum CatalogState { case idle, loading, ready, partial, unavailable, failed, timedOut }
    private struct Acknowledgement: Decodable {
        let verified: Bool
        let transactionID: String
        let productID: String?
        let credited: Bool?
        let environment: String?
        let refreshReceipt: Bool?
    }
    private let receiptReader = PurchaseReceiptReader()
    private var preflight: UUID?
    private enum TransactionKey: Hashable {
        case store(String)
        case queue(ObjectIdentifier)

        init(_ transaction: SKPaymentTransaction) {
            if let id = transaction.transactionIdentifier { self = .store(id) }
            else { self = .queue(ObjectIdentifier(transaction)) }
        }
    }

    @Published private(set) var packs: [CoinPack] = []
    @Published private var products: [String: SKProduct] = [:]
    @Published private var catalogState = CatalogState.idle
    @Published private(set) var buying = false
    @Published private var queuedProducts = Set<String>()
    var isLoading: Bool { catalogState == .loading }

    private weak var model: KiliModel?
    private var owner: UUID?
    private var request: SKProductsRequest?
    private var response: CheckedContinuation<[SKProduct], Error>?
    private var timeout: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var catalogID = UUID()
    private var observing = false
    private var submittedProduct: String?
    private var resolvedOwners: [String: UUID] = [:]
    private var resolvingOwners = Set<String>()
    private var deliveries = Set<TransactionKey>()
    private var deliveryTail: Task<Void, Never>?
    private var finishing = Set<TransactionKey>()
    private var reported = Set<TransactionKey>()
    private var deferred = Set<ObjectIdentifier>()

    private override init() {
        super.init()
        guard let url = Bundle.main.url(forResource: "CoinPacks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([CoinPack].self, from: data),
              items.map(\.slot).sorted() == Array(1...7),
              Set(items.map(\.productID)).count == items.count,
              items.allSatisfy({ $0.coins > 0 && $0.price > 0 && !$0.productID.isEmpty })
        else { return }
        packs = items.sorted { $0.slot < $1.slot }
    }

    func attach(_ model: KiliModel) {
        self.model = model
        if owner != model.userID {
            owner = model.userID
            catalogID = UUID()
            loading?.cancel()
            loading = nil
            finishLookup(.failure(CancellationError()))
            preflight = nil
            products = [:]
            catalogState = .idle
            submittedProduct = nil
            reported.removeAll()
            deferred.removeAll()
        }
        let queue = SKPaymentQueue.default()
        if !observing {
            observing = true
            queue.add(self)
        }
        handle(queue.transactions, in: queue)
    }

    func reload(_ model: KiliModel) async {
        if loading == nil { reported.removeAll() }
        attach(model)
        guard let account = model.userID else { return }
        if let loading { await loading.value; return }
        guard !packs.isEmpty else {
            catalogState = .failed
            model.walletNotice("Coin packs unavailable", "The coin catalog could not be read.", for: account)
            return
        }
        let attempt = UUID()
        catalogID = attempt
        catalogState = .loading
        products = [:]
        let task = Task {
            do {
                let result = await fetchProducts()
                guard catalogID == attempt, model.userID == account else { return }
                let returned = try result.get()
                products = Dictionary(returned.map { ($0.productIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
                let count = packs.filter { storeOffer($0) != nil }.count
                if count == 0 || !SKPaymentQueue.canMakePayments() {
                    catalogState = .unavailable
                    let message = SKPaymentQueue.canMakePayments()
                        ? "The store returned no prices. Check the store configuration and pull down to retry."
                        : "Purchases are restricted on this iPhone."
                    model.walletNotice("Purchases unavailable", message, for: account)
                } else {
                    catalogState = count == packs.count ? .ready : .partial
                    if count < packs.count {
                        model.walletNotice("Some packs are unavailable", "Select an available pack or pull down to reload prices.", for: account)
                    }
                }
            } catch {
                guard catalogID == attempt, model.userID == account else { return }
                if (error as? URLError)?.code == .timedOut {
                    catalogState = .timedOut
                    model.walletNotice("Store timed out", "Pull down to reload coin packs.", for: account)
                } else {
                    catalogState = .failed
                    model.walletNotice("Purchases unavailable", "Coin packs could not be loaded. Pull down to try again.", for: account)
                }
            }
        }
        loading = task
        await task.value
        if catalogID == attempt { loading = nil }
    }

    private func fetchProducts() async -> Result<[SKProduct], Error> {
        guard !Task.isCancelled else { return .failure(CancellationError()) }
        do {
            let items: [SKProduct] = try await withCheckedThrowingContinuation { continuation in
                let query = SKProductsRequest(productIdentifiers: Set(packs.map(\.productID)))
                response = continuation
                request = query
                query.delegate = self
                query.start()
                timeout = Task {
                    try? await Task.sleep(for: .seconds(20))
                    guard !Task.isCancelled, request === query else { return }
                    finishLookup(.failure(URLError(.timedOut)))
                }
            }
            return .success(items)
        } catch { return .failure(error) }
    }

    private func finishLookup(_ result: Result<[SKProduct], Error>) {
        timeout?.cancel()
        timeout = nil
        request?.delegate = nil
        if case .failure = result { request?.cancel() }
        request = nil
        response?.resume(with: result)
        response = nil
    }

    nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        Task { @MainActor in
            guard self.request === request else { return }
            let invalid = Set(response.invalidProductIdentifiers)
            finishLookup(.success(response.products.filter { !invalid.contains($0.productIdentifier) }))
        }
    }

    nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
        Task { @MainActor in
            if self.request === request { finishLookup(.failure(error)) }
        }
    }

    func price(_ pack: CoinPack) -> String? {
        guard let product = products[pack.productID] else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = product.priceLocale
        return formatter.string(from: product.price)
    }

    private func storeOffer(_ pack: CoinPack) -> SKProduct? {
        guard price(pack) != nil else { return nil }
        return products[pack.productID]
    }

    func eligible(_ pack: CoinPack) -> Bool {
        guard let owner, model?.userID == owner else { return false }
        return storeOffer(pack) != nil && SKPaymentQueue.canMakePayments()
    }

    func available(_ pack: CoinPack) -> Bool {
        !buying && !queuedProducts.contains(pack.productID) && eligible(pack)
    }

    func buy(_ pack: CoinPack) {
        let queue = SKPaymentQueue.default()
        syncQueue(queue)
        guard let account = model?.userID else { return }
        guard available(pack), let product = storeOffer(pack) else {
            model?.walletNotice("Purchase unavailable", "Select an available coin pack and try again.", for: account)
            return
        }
        guard let model else { return }
        let check = UUID()
        preflight = check
        syncQueue(queue)
        Task {
            defer {
                if preflight == check { preflight = nil }
                syncQueue(queue)
            }
            do {
                let store = try await checkoutStore()
                guard model.userID == account, preflight == check else { return }
                struct Eligibility: Decodable { let eligible: Bool }
                var fields = ["action": "checkout", "store": store, "productID": pack.productID, "coins": String(pack.coins)]
                #if DEBUG && targetEnvironment(simulator)
                if store == "Xcode" { fields.merge(try SimulatorPurchaseProof.checkoutIdentity()) { _, new in new } }
                #endif
                let data = try await model.walletRequest(fields)
                guard try JSONDecoder().decode(Eligibility.self, from: data).eligible else {
                    throw KiliFailure("This store cannot complete purchases for this account.")
                }
                guard owner == account, model.userID == account, preflight == check else { return }
                guard products[pack.productID] === product, SKPaymentQueue.canMakePayments(),
                      !queue.transactions.contains(where: { belongs($0, to: account) && $0.payment.productIdentifier == pack.productID })
                else { throw KiliFailure("The offer changed. Refresh your wallet before trying again.") }
                let payment = SKMutablePayment(product: product)
                payment.applicationUsername = account.wire
                payment.quantity = 1
                submittedProduct = product.productIdentifier
                queue.add(payment)
            } catch { model.walletNotice("Purchase unavailable", error.localizedDescription, for: account) }
        }
    }

    private func checkoutStore() async throws -> String {
        let identity = try? await AppTransaction.shared
        let environment: AppStore.Environment?
        if case let .verified(app)? = identity, app.bundleID == Bundle.main.bundleIdentifier {
            environment = app.environment
        } else { environment = nil }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorPurchaseProof.enabled {
            guard environment == nil || environment == .xcode else {
                throw KiliFailure("The selected store does not match the running app. Open Kili from Xcode.")
            }
            return "Xcode"
        }
        #endif
        if environment == .xcode { throw KiliFailure("This configuration cannot complete a local purchase.") }
        let sandbox = environment == .sandbox || Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        return sandbox ? "Sandbox" : "Production"
    }

    private func belongs(_ transaction: SKPaymentTransaction, to account: UUID) -> Bool {
        if let name = transaction.payment.applicationUsername { return UUID(uuidString: name) == account }
        if let id = transaction.transactionIdentifier, let verified = resolvedOwners[id] { return verified == account }
        if transaction.transactionState == .purchased { return false }
        return owner == account && submittedProduct == transaction.payment.productIdentifier
    }

    private func resolveOwner(_ transaction: SKPaymentTransaction, in queue: SKPaymentQueue) {
        guard transaction.transactionState == .purchased, transaction.payment.applicationUsername == nil,
              let id = transaction.transactionIdentifier, resolvedOwners[id] == nil,
              resolvingOwners.insert(id).inserted else { return }
        let submittingAccount = submittedProduct == transaction.payment.productIdentifier ? owner : nil
        Task {
            defer {
                resolvingOwners.remove(id)
                if let submittingAccount, owner == submittingAccount, resolvedOwners[id] == nil,
                   submittedProduct == transaction.payment.productIdentifier {
                    submittedProduct = nil
                    model?.walletNotice("Purchase awaiting verification", "Open your wallet or pull down to retry.", for: submittingAccount)
                }
                syncQueue(queue)
            }
            for await result in StoreKit.Transaction.unfinished {
                guard case let .verified(proof) = result, String(proof.id) == id,
                      proof.appBundleID == Bundle.main.bundleIdentifier,
                      proof.productID == transaction.payment.productIdentifier,
                      let account = proof.appAccountToken else { continue }
                resolvedOwners[id] = account
                if owner == account { handle([transaction], in: queue) }
                return
            }
        }
    }

    private func syncQueue(_ queue: SKPaymentQueue) {
        guard let owner, model?.userID == owner else {
            queuedProducts = []
            buying = false
            return
        }
        let transactions = queue.transactions.filter { belongs($0, to: owner) }
        queuedProducts = Set(transactions.map { $0.payment.productIdentifier })
        for transaction in queue.transactions where transaction.transactionState == .purchased
            && transaction.payment.applicationUsername == nil
            && transaction.transactionIdentifier.flatMap({ resolvedOwners[$0] }) == nil {
            queuedProducts.insert(transaction.payment.productIdentifier)
        }
        buying = preflight != nil || submittedProduct != nil || transactions.contains {
            let key = TransactionKey($0)
            return $0.transactionState == .purchasing || deliveries.contains(key) || finishing.contains(key)
        }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in handle(transactions, in: queue) }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, removedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            for transaction in transactions {
                let key = TransactionKey(transaction)
                finishing.remove(key)
                reported.remove(key)
                deferred.remove(ObjectIdentifier(transaction))
                if let id = transaction.transactionIdentifier { resolvedOwners.removeValue(forKey: id) }
            }
            syncQueue(queue)
        }
    }

    private func handle(_ transactions: [SKPaymentTransaction], in queue: SKPaymentQueue) {
        log.debug("Payment queue delivered \(transactions.count, privacy: .public) updates. Signed in: \(self.owner != nil, privacy: .public).")
        guard let account = owner, model?.userID == account else { syncQueue(queue); return }
        for transaction in transactions {
            log.debug("Payment state \(transaction.transactionState.rawValue, privacy: .public). Account tag present: \(transaction.payment.applicationUsername != nil, privacy: .public).")
            guard belongs(transaction, to: account) else {
                if transaction.payment.applicationUsername == nil, transaction.transactionState == .failed {
                    finish(transaction, in: queue)
                } else {
                    resolveOwner(transaction, in: queue)
                }
                continue
            }
            let key = TransactionKey(transaction)
            guard !finishing.contains(key) else { continue }
            if transaction.transactionState != .purchasing, transaction.transactionState != .deferred,
               submittedProduct == transaction.payment.productIdentifier {
                submittedProduct = nil
            }
            switch transaction.transactionState {
            case .purchasing: break
            case .deferred:
                if deferred.insert(ObjectIdentifier(transaction)).inserted {
                    model?.walletNotice("Purchase pending", "Your purchase is waiting for approval.", for: account)
                }
            case .failed:
                finish(transaction, in: queue)
                if (transaction.error as? SKError)?.code == .paymentCancelled {
                    model?.walletNotice("Purchase canceled", "No coins were added.", for: account)
                } else {
                    model?.walletNotice("Purchase unsuccessful", "Please try again.", for: account)
                }
            case .restored:
                // Consumable packs never grant coins through a restoration.
                finish(transaction, in: queue)
            case .purchased:
                scheduleDelivery(transaction, for: account, queue: queue)
            @unknown default: break
            }
        }
        syncQueue(queue)
    }

    private func finish(_ transaction: SKPaymentTransaction, in queue: SKPaymentQueue) {
        if finishing.insert(TransactionKey(transaction)).inserted { queue.finishTransaction(transaction) }
    }

    private func scheduleDelivery(_ transaction: SKPaymentTransaction, for account: UUID, queue: SKPaymentQueue) {
        let key = TransactionKey(transaction)
        guard !reported.contains(key), deliveries.insert(key).inserted else { return }
        let preceding = deliveryTail
        deliveryTail = Task {
            await preceding?.value
            if owner == account, model?.userID == account {
                await deliver(transaction, for: account, queue: queue)
            }
            deliveries.remove(key)
            if deliveries.isEmpty { deliveryTail = nil }
            syncQueue(queue)
        }
    }

    private func deliver(_ transaction: SKPaymentTransaction, for account: UUID, queue: SKPaymentQueue) async {
        guard let model else { return }
        let product = transaction.payment.productIdentifier
        var confirmed = false
        do {
            guard let id = transaction.transactionIdentifier, !id.isEmpty, transaction.payment.quantity == 1,
                  packs.contains(where: { $0.productID == product }) else {
                throw KiliFailure("The purchase details could not be confirmed.")
            }
            let receipt = try await verify(id: id, product: product, owner: account, model: model)
            guard receipt.verified, receipt.transactionID == id, receipt.productID == product else {
                throw KiliFailure("The purchase could not be verified.")
            }
            confirmed = true
            guard model.userID == account else { return }
            try await model.refreshWallet()
            guard model.userID == account else { return }
            finish(transaction, in: queue)
            if receipt.credited != false {
                model.walletNotice("Purchase complete", "Your coins are in your wallet.", for: account)
            }
        } catch {
            guard model.userID == account, reported.insert(TransactionKey(transaction)).inserted else { return }
            log.error("Wallet delivery pending. Domain: \((error as NSError).domain, privacy: .public), code: \((error as NSError).code, privacy: .public).")
            if confirmed {
                model.walletNotice("Purchase recorded", "Pull down in your wallet to refresh the balance.", for: account)
            } else {
                model.walletNotice("Purchase awaiting verification", "Open your wallet or pull down to retry.", for: account)
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func acknowledgeSimulator(_ fields: [String: String], model: KiliModel, owner: UUID) async throws -> Acknowledgement {
        guard model.userID == owner else { throw CancellationError() }
        let data = try await model.walletRequest(fields)
        let answer = try JSONDecoder().decode(Acknowledgement.self, from: data)
        guard answer.verified, answer.environment == "Xcode", answer.credited != nil,
              answer.productID == fields["productID"], answer.transactionID == fields["transactionID"] else {
            throw KiliFailure("The purchase is awaiting verification.")
        }
        return answer
    }

    func reconcilePreviousPurchases(_ model: KiliModel) async throws {
        guard SimulatorPurchaseProof.enabled, let account = model.userID else { return }
        do {
            try await SimulatorPurchaseProof.reconcile(owner: account, packs: packs) { fields in
                _ = try await self.acknowledgeSimulator(fields, model: model, owner: account)
            }
        } catch {
            // An earlier order in this batch may already have reached the wallet.
            if model.userID == account { try? await model.refreshWallet() }
            throw error
        }
    }
    #endif

    private func verify(id: String, product: String, owner: UUID, model: KiliModel) async throws -> Acknowledgement {
        func submit(_ fields: [String: String]) async throws -> Acknowledgement {
            guard model.userID == owner else { throw CancellationError() }
            let data = try await model.walletRequest(fields)
            return try JSONDecoder().decode(Acknowledgement.self, from: data)
        }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorPurchaseProof.enabled, let pack = packs.first(where: { $0.productID == product }) {
            let fields = try await SimulatorPurchaseProof.pending(id: id, pack: pack, owner: owner)
            return try await acknowledgeSimulator(fields, model: model, owner: owner)
        }
        #endif
        func fields(_ receipt: Data) -> [String: String] {
            ["action": "verifyReceipt", "transactionID": id, "productID": product, "receipt": receipt.base64EncodedString()]
        }
        var result = try await submit(fields(receiptReader.read()))
        if result.refreshReceipt == true, result.transactionID == id {
            result = try await submit(fields(receiptReader.read(forceRefresh: true)))
        }
        guard result.environment == "Production" || result.environment == "Sandbox" else {
            throw KiliFailure("The App Store has not verified this purchase.")
        }
        return result
    }
}
