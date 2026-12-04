import SwiftUI
import StoreKit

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

private struct HelperBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.56, green: 0.93, blue: 0.99),
                                Color(red: 0.79, green: 0.80, blue: 1),
                                Color(red: 0.93, green: 0.79, blue: 0.98),
                                Color(red: 0.61, green: 0.86, blue: 0.99)],
                       startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
    }
}

private struct HelperHeader: View {
    var body: some View {
        Image("HelperHeader").resizable().scaledToFit()
            .accessibilityLabel("AI Life Helper. How can I help you today?")
    }
}

struct AssistantView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var consent = false
    @State private var opening = false
    @State private var prompt = ""

    var body: some View {
        ZStack {
            HelperBackdrop()
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HelperHeader()
                        Spacer(minLength: 25)
                        Text("What can I do for you?")
                            .font(.headline.italic()).padding(.horizontal, 20).padding(.bottom, 12)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(HelperTopic.allCases) { topic in
                                Button { begin(topic.details.prompt) } label: {
                                    VStack(spacing: 7) {
                                        AssetIcon(topic.details.icon, size: 43)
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
                        PrimaryButton(title: "Try it now") { begin("") }
                            .padding(.horizontal, 30).padding(.bottom, 18)
                    }
                    .frame(minHeight: geometry.size.height)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("Use AI Helper?", isPresented: $consent) {
            Button("Disagree", role: .cancel) {}
            Button("Agree") { opening = true }
        } message: {
            Text("Kili sends your message and recent conversation context to OpenAI for a reply. Kili keeps response records for retries. OpenAI’s service retention policies apply.")
        }
        .navigationDestination(isPresented: $opening) { AssistantChatView(initialPrompt: prompt) }
    }

    private func begin(_ text: String) {
        guard model.requireAccount() else { return }
        prompt = text
        consent = true
    }
}

private struct HelperMessage: Identifiable {
    let id = UUID()
    var text: String
    var mine: Bool
    var time = Date()
}

private struct AssistantChatView: View {
    @EnvironmentObject private var model: KiliModel
    @Environment(\.scenePhase) private var phase
    @State private var draft: String
    @State private var messages: [HelperMessage] = []
    @State private var requestID = UUID()
    @State private var session = UUID()
    @State private var seconds = 0
    @State private var leaseStarted: Date?
    @State private var visible = false
    @State private var activeLease = false
    @State private var starting = false
    @State private var sending = false
    @State private var warned = false
    @State private var lowTime = false
    @State private var viewWallet = false
    @State private var clockTask: Task<Void, Never>?

    init(initialPrompt: String) { _draft = State(initialValue: initialPrompt) }

    var body: some View {
        ZStack {
            HelperBackdrop()
            VStack(spacing: 5) {
                HelperHeader().frame(maxHeight: 160)
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { time in
                        let elapsed = leaseStarted.map { Int(time.date.timeIntervalSince($0)) } ?? 0
                        let remaining = max(0,seconds - max(0,elapsed))
                        Text(String(format: "%02d:%02d:%02d", remaining / 3600, remaining % 3600 / 60, remaining % 60))
                            .font(.caption.monospacedDigit()).accessibilityLabel("Remaining time")
                            .accessibilityValue("\(remaining) seconds")
                    }
                    Spacer()
                    Button("My wallet") { viewWallet = true }.font(.caption.bold())
                }.padding(.horizontal, 20)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(messages) { message in
                                VStack(alignment: message.mine ? .trailing : .leading, spacing: 3) {
                                    Text(message.text)
                                        .padding(12)
                                        .foregroundStyle(message.mine ? Color.primary : .white)
                                        .background(message.mine ? Color.white : Color.indigo,
                                                    in: RoundedRectangle(cornerRadius: 15))
                                    Text(message.time, style: .time).font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
                                .padding(message.mine ? .leading : .trailing, 36).id(message.id)
                            }
                            if sending { ProgressView().accessibilityLabel("Waiting for a reply") }
                        }.padding(16)
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                HStack(spacing: 8) {
                    TextField("Your message", text: $draft, axis: .vertical)
                        .lineLimit(1...4).disabled(sending)
                        .onChange(of: draft) { _, _ in requestID = UUID() }
                    Button("Send") { send() }
                        .font(.subheadline.bold()).padding(.horizontal, 17).padding(.vertical, 9)
                        .foregroundStyle(.white).background(.indigo.gradient, in: Capsule())
                        .disabled(sending || starting)
                }
                .padding(.leading, 16).padding(5)
                .background(.white, in: Capsule()).padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
        .navigationTitle("AI Helper").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $viewWallet) { WalletView() }
        .alert(seconds > 0 ? "Less than 10 minutes left" : "No assistant time left", isPresented: $lowTime) {
            Button("Not now", role: .cancel) {}
            Button("View wallet") { viewWallet = true }
        } message: {
            Text(seconds > 0 ? "You can continue with your remaining time or open your wallet." : "Your draft is here when you return.")
        }
        .onAppear {
            visible = true
            seconds = model.seconds
            if seconds > 0 { startClock() }
        }
        .onDisappear { visible = false; stopClock() }
        .onChange(of: phase) { _, phase in
            if phase == .active, visible, model.seconds > 0 { startClock() } else { stopClock() }
        }
    }

    private func warnIfNeeded() {
        if seconds < 600 && !warned { warned = true; lowTime = true }
    }

    private func startClock() {
        guard !starting, !activeLease, visible, phase == .active else { return }
        starting = true
        let id = UUID()
        session = id
        clockTask = Task { @MainActor in
            defer { if session == id { starting = false } }
            do {
                let remaining = try await model.assistantClock(action: "start", sessionID: id)
                guard !Task.isCancelled, session == id, visible, phase == .active else {
                    _ = try? await model.assistantClock(action: "stop", sessionID: id)
                    return
                }
                seconds = remaining
                starting = false
                activeLease = true
                leaseStarted = .now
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
        starting = false
        leaseStarted = nil
        if activeLease {
            activeLease = false
            Task { _ = try? await model.assistantClock(action: "stop", sessionID: id) }
        }
    }

    private func send() {
        guard !sending else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { model.alert("Enter a message."); return }
        guard text.count <= 2000 else { model.alert("Keep your message under 2,000 characters."); return }
        guard seconds > 0 else { lowTime = true; return }
        guard activeLease else { startClock(); return }
        let owner = model.userID
        let id = session
        let prior = messages.suffix(4).map { ($0.mine ? "User: " : "Assistant: ") + String($0.text.prefix(900)) }
        let input = (prior + ["User: " + text]).joined(separator: "\n\n")
        sending = true
        model.perform {
            defer { sending = false }
            do {
                let result = try await model.assistant(text: input, requestID: requestID, sessionID: id)
                guard model.userID == owner else { return }
                messages.append(HelperMessage(text: text, mine: true))
                messages.append(HelperMessage(text: result.text, mine: false))
                draft = ""
                seconds = result.seconds
                warnIfNeeded()
            } catch {
                if session == id { stopClock() }
                throw error
            }
        }
    }
}

struct WalletView: View {
    @EnvironmentObject private var model: KiliModel
    @ObservedObject private var purchases = KiliPurchases.shared
    @State private var purchase: CoinPack?
    @State private var timeConfirmation = false
    @State private var exchangeID = UUID()
    @State private var exchanging = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("MY WALLET").font(.headline.weight(.black))
                            Text("\(model.coins) coins").font(.title2.bold())
                            Text("For use in Kili. Purchased coins do not expire.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image("WalletStack").resizable().scaledToFit().frame(maxWidth: 145, maxHeight: 126)
                            .accessibilityHidden(true)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                            count: typeSize.isAccessibilitySize ? 2 : 3), spacing: 10) {
                        ForEach(purchases.packs) { pack in
                            let available = purchases.available(pack)
                            Button {
                                guard model.requireAccount() else { return }
                                purchase = pack
                            } label: {
                                VStack(spacing: 5) {
                                    AssetIcon("Coin", size: 41)
                                    Text(pack.coins.map { "\($0) coins" } ?? "Pack \(pack.slot)")
                                        .font(.caption.weight(.medium))
                                    Text(purchases.price(pack) ?? "Coming soon")
                                        .font(.caption2.bold()).lineLimit(1)
                                        .frame(maxWidth: .infinity, minHeight: 23)
                                        .foregroundStyle(.white)
                                        .background(available ? Color.indigo.gradient : Color.gray.gradient, in: Capsule())
                                }
                                .padding(11).frame(maxWidth: .infinity, minHeight: 113)
                                .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain).disabled(!available)
                        }
                    }
                    if let offer = purchases.timeOffer {
                        Button {
                            if model.requireAccount() { timeConfirmation = true }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("AI Helper time").font(.headline)
                                    Text(offer.duration).font(.subheadline)
                                }
                                Spacer()
                                AssetIcon("Coin", size: 24)
                                Text("\(offer.coins)").font(.headline)
                            }.padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16))
                        }.buttonStyle(.plain).disabled(exchanging)
                    }
                }.padding(18)
            }
            .refreshable {
                do { try await model.refresh(); purchases.load(model) }
                catch { model.alert(error.localizedDescription) }
            }
        }
        .navigationTitle("My wallet").navigationBarTitleDisplayMode(.inline)
        .onAppear { purchases.load(model) }
        .alert("Buy this coin pack?", isPresented: Binding(get: { purchase != nil }, set: { if !$0 { purchase = nil } }), presenting: purchase) { pack in
            Button("Cancel", role: .cancel) {}
            Button("Buy") { purchases.buy(pack) }
        } message: { pack in
            Text("\(pack.coins ?? 0) coins for \(purchases.price(pack) ?? "").")
        }
        .alert("Exchange coins for AI time?", isPresented: $timeConfirmation, presenting: purchases.timeOffer) { offer in
            Button("Cancel", role: .cancel) {}
            Button("Confirm") { exchange(offer) }
        } message: { offer in
            Text("Spend \(offer.coins) coins for \(offer.duration) of AI Helper time.")
        }
    }

    private func exchange(_ offer: AssistantTimeOffer) {
        guard !exchanging else { return }
        exchanging = true
        model.perform {
            defer { exchanging = false }
            struct Result: Decodable { let granted: Bool }
            let data = try await model.walletRequest(["action":"exchange", "requestID":exchangeID.uuidString,
                                                      "coins":String(offer.coins), "seconds":String(offer.seconds)])
            guard try JSONDecoder().decode(Result.self, from: data).granted else {
                throw KiliFailure("The time exchange could not be confirmed.")
            }
            try await model.refresh()
            exchangeID = UUID()
            model.notice("Time added", "\(offer.duration) has been added to AI Helper.")
        }
    }
}

struct AssistantTimeOffer: Decodable {
    let coins: Int
    let seconds: Int
    var duration: String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

struct CoinPack: Identifiable, Decodable {
    let slot: Int
    let price: Decimal?
    let coins: Int?
    let productID: String?
    var id: Int { slot }
}

@MainActor
final class KiliPurchases: NSObject, ObservableObject, SKProductsRequestDelegate, SKPaymentTransactionObserver {
    static let shared = KiliPurchases()
    @Published private(set) var packs: [CoinPack] = []
    @Published private var products: [String: SKProduct] = [:]
    @Published private var approved: [String: Int] = [:]
    @Published private(set) var timeOffer: AssistantTimeOffer?
    @Published private var buying = false
    private weak var model: KiliModel?
    private var owner: UUID?
    private var request: SKProductsRequest?
    private var loading: Task<Void,Never>?
    private var observing = false
    private var delivering: Set<String> = []
    private var announcedDeferred: Set<ObjectIdentifier> = []
    private var catalogError: String?

    private override init() {
        super.init()
        do {
            guard let url = Bundle.main.url(forResource: "CoinPacks", withExtension: "json") else {
                throw KiliFailure("Coin packs could not be loaded.")
            }
            let items = try JSONDecoder().decode([CoinPack].self, from: Data(contentsOf: url))
            guard items.map(\.slot).sorted() == Array(1...7) else {
                throw KiliFailure("Coin packs could not be loaded.")
            }
            packs = items.sorted { $0.slot < $1.slot }
        } catch {
            catalogError = "Coin packs could not be loaded."
        }
    }

    func attach(_ model: KiliModel) {
        self.model = model
        if !observing {
            observing = true
            SKPaymentQueue.default().add(self)
        }
        if owner != model.userID {
            owner = model.userID
            request?.cancel()
            request = nil
            loading?.cancel()
            approved = [:]
            products = [:]
            timeOffer = nil
            buying = false
        }
        if owner != nil {
            let queue = SKPaymentQueue.default()
            paymentQueue(queue, updatedTransactions: queue.transactions)
        }
    }

    func load(_ model: KiliModel) {
        attach(model)
        if let catalogError { model.alert(catalogError); return }
        let filled = packs.filter { ($0.coins ?? 0) > 0 && ($0.price ?? 0) > 0 && $0.productID?.isEmpty == false }
        guard let account = model.userID else { return }
        loading?.cancel()
        request?.cancel()
        request = nil
        products = [:]
        approved = [:]
        loading = Task {
            struct Offer: Decodable { let productID: String; let coins: Int }
            struct Offers: Decodable { let offers: [Offer]; let timeOffer: AssistantTimeOffer? }
            do {
                let data = try await model.walletRequest(["action":"offers"])
                let answer = try JSONDecoder().decode(Offers.self, from: data)
                guard !Task.isCancelled, model.userID == account else { return }
                timeOffer = answer.timeOffer
                let matches = answer.offers.filter { offer in
                    filled.contains { $0.productID == offer.productID && $0.coins == offer.coins }
                }
                approved = Dictionary(matches.map { ($0.productID,$0.coins) }, uniquingKeysWith: { first,_ in first })
                guard !approved.isEmpty else { return }
                let query = SKProductsRequest(productIdentifiers: Set(approved.keys))
                query.delegate = self
                request = query
                query.start()
            } catch {
                if !Task.isCancelled && model.userID == account { model.alert(error.localizedDescription) }
            }
        }
    }

    func available(_ pack: CoinPack) -> Bool {
        guard let id = pack.productID, let quantity = pack.coins else { return false }
        return !buying && model?.userID != nil && approved[id] == quantity && products[id] != nil && SKPaymentQueue.canMakePayments()
    }

    func price(_ pack: CoinPack) -> String? {
        guard let id = pack.productID, let product = products[id] else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = product.priceLocale
        return formatter.string(from: product.price)
    }

    func buy(_ pack: CoinPack) {
        guard available(pack), let account = model?.userID, let id = pack.productID, let product = products[id] else {
            model?.alert("This coin pack is currently unavailable.")
            return
        }
        buying = true
        let payment = SKMutablePayment(product: product)
        payment.applicationUsername = account.uuidString.lowercased()
        SKPaymentQueue.default().add(payment)
    }

    nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        Task { @MainActor in
            guard self.request === request else { return }
            products = Dictionary(response.products.map { ($0.productIdentifier,$0) }, uniquingKeysWith: { first,_ in first })
            self.request = nil
            if !response.invalidProductIdentifiers.isEmpty { model?.alert("Some coin packs are unavailable in the store.") }
        }
    }

    nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.request === request else { return }
            self.request = nil
            model?.alert("Coin prices could not be loaded. Pull down to try again.")
        }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            for transaction in transactions {
                guard let account = model?.userID,
                      transaction.payment.applicationUsername?.lowercased() == account.uuidString.lowercased() else { continue }
                switch transaction.transactionState {
                case .purchasing:
                    buying = true
                case .deferred:
                    buying = false
                    if announcedDeferred.insert(ObjectIdentifier(transaction)).inserted {
                        model?.notice("Purchase pending", "Your purchase is waiting for approval.")
                    }
                case .failed:
                    buying = false
                    queue.finishTransaction(transaction)
                    if (transaction.error as? SKError)?.code != .paymentCancelled {
                        model?.alert("Your purchase could not be completed.")
                    }
                case .purchased, .restored:
                    await deliver(transaction, account: account, queue: queue)
                @unknown default: break
                }
            }
        }
    }

    private func deliver(_ transaction: SKPaymentTransaction, account: UUID, queue: SKPaymentQueue) async {
        guard let model, let id = transaction.transactionIdentifier, delivering.insert(id).inserted else { return }
        defer { delivering.remove(id); if model.userID == account { buying = false } }
        do {
            struct Receipt: Decodable { let verified: Bool; let transactionID: String }
            let data = try await model.walletRequest(["action":"verify", "transactionID":id,
                                                      "productID":transaction.payment.productIdentifier])
            let receipt = try JSONDecoder().decode(Receipt.self, from: data)
            guard receipt.verified, receipt.transactionID == id, model.userID == account else { return }
            queue.finishTransaction(transaction)
            try await model.refresh()
        } catch {
            if model.userID == account { model.alert("Your purchase is awaiting verification. Open your wallet to retry.") }
        }
    }
}


