import SwiftUI
import PDFKit

private struct PortraitCollage: View {
    var body: some View {
        Image("WelcomeCollage")
            .resizable()
            .clipShape(PortraitOutlines())
            .aspectRatio(312.0 / 324.0, contentMode: .fit)
            .accessibilityHidden(true)
    }

    private struct PortraitOutlines: Shape {
        func path(in rect: CGRect) -> Path {
            // Circle bounds in the original 312 by 324 point design export.
            let circles: [(x: CGFloat, y: CGFloat, diameter: CGFloat)] = [
                (15, 9, 29), (48, 16, 154), (209, 9, 79), (146, 98, 126),
                (20.5, 162, 65), (90.5, 176, 79), (144.5, 216.5, 79), (251, 207, 40.5)
            ]
            var outline = Path()
            for circle in circles {
                outline.addEllipse(in: CGRect(x: circle.x, y: circle.y,
                                              width: circle.diameter, height: circle.diameter))
            }
            return outline.applying(CGAffineTransform(scaleX: rect.width / 312, y: rect.height / 324))
                .offsetBy(dx: rect.minX, dy: rect.minY)
        }
    }
}

private struct AccountPage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { safe in
            GeometryReader { canvas in
                ScrollView {
                    content()
                        .padding(.horizontal, 30)
                        // Leave room for the secondary link below the original welcome button.
                        .padding(.bottom, max(8, safe.safeAreaInsets.bottom + 26 - 48))
                        .frame(minHeight: canvas.size.height)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .background { Backdrop() }
    }
}

private struct AccountActions<Secondary: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder var secondary: () -> Secondary

    var body: some View {
        VStack(spacing: 4) {
            PrimaryButton(title: title, action: action)
            ZStack {
                Color.clear.frame(height: 44)
                secondary()
            }
        }
    }
}

struct WelcomeView: View {
    let returning: Bool
    @EnvironmentObject private var model: KiliModel

    var body: some View {
        AccountPage {
            VStack(spacing: 0) {
                Spacer(minLength: 18)
                Image("BrandMark").resizable().scaledToFit()
                    .frame(width: 74, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 19))
                    .accessibilityLabel("Kili")
                Text("Kili").font(.system(size: 43, weight: .black, design: .rounded))
                    .padding(.top, 6)
                Spacer(minLength: 10)
                PortraitCollage()
                    .frame(maxWidth: 350, maxHeight: 350)
                Spacer(minLength: 18)
                AccountActions(title: model.resumingAccount ? "Please wait…" : (returning ? "Continue" : "Welcome to Kili")) {
                    if returning { model.continueSavedAccount() } else { model.beginSignIn() }
                } secondary: {
                    if returning {
                        Button("Switch account") { model.switchAccount() }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                }
                .disabled(model.resumingAccount)
            }
        }
    }
}

private enum Agreement: String, Identifiable {
    case terms = "Terms of Service", privacy = "Privacy Policy"
    var id: Self { self }
    var resource: String { self == .terms ? "TermsOfService" : "PrivacyPolicy" }
}

private struct AgreementReader: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let reader = PDFView()
        reader.autoScales = true
        reader.displayDirection = .vertical
        reader.displayMode = .singlePageContinuous
        reader.document = document
        return reader
    }
    func updateUIView(_ reader: PDFView, context: Context) {}
}

private struct LegalView: View {
    let agreement: Agreement
    @EnvironmentObject private var model: KiliModel
    @State private var document: PDFDocument?

    var body: some View {
        ZStack {
            Backdrop()
            if let document { AgreementReader(document: document) }
        }
        .navigationTitle(agreement.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let url = Bundle.main.url(forResource: agreement.resource, withExtension: "pdf"),
                  let pdf = PDFDocument(url: url) else {
                model.alert("This document could not be opened.")
                return
            }
            document = pdf
        }
    }
}

struct AccountView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var email = ""
    @State private var password = ""
    @State private var registering = false
    @State private var confirmation = ""
    @State private var agreed = false
    @State private var submitting = false
    @State private var agreement: Agreement?
    @FocusState private var focused: Field?
    private enum Field { case email, password, confirmation }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var editing: Bool { focused != nil }
    private var compactCollageHeight: CGFloat { registering ? 66 : 88 }

    var body: some View {
        AccountPage {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image("BrandMark").resizable().frame(width: editing ? 36 : 50, height: editing ? 36 : 50)
                        .clipShape(RoundedRectangle(cornerRadius: editing ? 10 : 13)).accessibilityHidden(true)
                    Text("Kili").font(.system(size: editing ? 27 : 33, weight: .black, design: .rounded))
                }
                .padding(.top, editing ? 8 : 18)
                Color.clear
                    .frame(minHeight: editing ? compactCollageHeight : 92,
                           maxHeight: editing ? compactCollageHeight : .infinity)
                    .overlay {
                        PortraitCollage()
                            .frame(maxWidth: 320, maxHeight: 320)
                            .padding(.vertical, editing ? 2 : 6)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { focused = nil }
                    .accessibilityHidden(true)
                accountFields
                AccountActions(title: submitting ? "Please wait…" : (registering ? "Sign up" : "Sign in"),
                               action: submit) {
                    accountSwitch
                }
                .padding(.top, editing ? 8 : 14)
                if editing { Spacer(minLength: 0) }
            }
            .disabled(submitting)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: editing)
        }
        .sheet(item: $agreement) { item in
            NavigationStack {
                LegalView(agreement: item)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { agreement = nil } } }
            }
        }
    }

    private var accountFields: some View {
        VStack(alignment: .leading, spacing: editing ? 8 : 14) {
            Text(registering ? "Create your account" : "Sign in")
                .font(.largeTitle.bold())
            TextField("Email address", text: $email)
                .keyboardType(.emailAddress).textContentType(.username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focused, equals: .email).submitLabel(.next)
                .onSubmit { focused = .password }.modifier(AccountFieldStyle(editing: editing))
            SecureField("Password", text: $password)
                .textContentType(registering ? .newPassword : .password)
                .focused($focused, equals: .password)
                .submitLabel(registering ? .next : .go)
                .onSubmit {
                    if registering { focused = .confirmation } else { submit() }
                }
                .modifier(AccountFieldStyle(editing: editing))
            if registering {
                SecureField("Confirm password", text: $confirmation)
                    .textContentType(.newPassword).focused($focused, equals: .confirmation)
                    .submitLabel(.go).onSubmit { submit() }.modifier(AccountFieldStyle(editing: editing))
            }
            HStack(alignment: .center, spacing: 2) {
                Button { agreed.toggle() } label: {
                    Text(agreed ? "✓" : "").font(.headline.bold())
                        .foregroundStyle(.white).frame(width: 22, height: 22)
                        .background(agreed ? Color.purple : .white,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.purple, lineWidth: 1))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("I agree to the Terms of Service and Privacy Policy")
                .accessibilityValue(agreed ? "Selected" : "Not selected")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) { agreementLinks }
                    VStack(alignment: .leading, spacing: 4) { agreementLinks }
                }
                .font(.footnote)
            }
            .padding(.horizontal, -6)
        }
    }

    private var accountSwitch: some View {
        HStack(spacing: 4) {
            Text(registering ? "Have an account?" : "Don’t have an account?")
            Button {
                focused = nil
                registering.toggle()
                password = ""
                confirmation = ""
            } label: {
                Text(registering ? "Sign in" : "Sign up")
                    .underline().bold().frame(minHeight: 44)
            }
        }
        .font(.subheadline).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var agreementLinks: some View {
        HStack(spacing: 3) {
            Text("I agree to the")
            Button { agreement = .terms } label: { Text("Terms of Service").underline() }
        }
        HStack(spacing: 3) {
            Text("and")
            Button { agreement = .privacy } label: { Text("Privacy Policy").underline() }
        }
    }

    private static func validEmail(_ email: String) -> Bool {
        let pattern = #"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+([.][A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*@[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?([.][A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$"#
        guard email.utf8.count <= 254, let separator = email.firstIndex(of: "@"),
              email[..<separator].utf8.count <= 64 else { return false }
        return email.range(of: pattern, options: .regularExpression) == email.startIndex..<email.endIndex
    }

    private func submit() {
        guard !submitting else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.validEmail(address) else {
            model.alert("Enter a valid email address.")
            return
        }
        guard !password.isEmpty else { model.alert("Enter your password."); return }
        if registering && !password.utf8.elementsEqual(confirmation.utf8) {
            model.alert("Your passwords do not match.")
            return
        }
        guard agreed else {
            model.alert("Agree to the Terms of Service and Privacy Policy to continue.")
            return
        }
        focused = nil
        submitting = true
        email = address
        let enteredPassword = password
        if registering {
            model.perform {
                defer { submitting = false }
                try await model.signUp(email: address, password: enteredPassword)
            }
            return
        }
        model.perform {
            do {
                try await model.signIn(email: address, password: enteredPassword)
                submitting = false
            } catch SignInError.registrationAvailable {
                model.notice("Use these details to sign up?", address, onCancel: cancelRegistration) {
                    confirmRegistration(email: address, initial: enteredPassword)
                }
            } catch {
                submitting = false
                throw error
            }
        }
    }

    private func cancelRegistration() {
        submitting = false
        focused = .email
    }

    private func confirmRegistration(email: String, initial: String) {
        model.confirmPasswords(initial: initial, onCancel: cancelRegistration) { chosen, repeated in
            guard !chosen.isEmpty, chosen.utf8.elementsEqual(repeated.utf8) else {
                model.notice("Kili", chosen.isEmpty ? "Enter a password." : "Your passwords do not match.", onCancel: cancelRegistration) {
                    confirmRegistration(email: email, initial: chosen)
                }
                return
            }
            password = chosen
            model.perform {
                defer { submitting = false }
                try await model.signUp(email: email, password: chosen)
            }
        }
    }
}

private struct AccountFieldStyle: ViewModifier {
    let editing: Bool

    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).frame(minHeight: editing ? 46 : 52)
            .background(.white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.black.opacity(0.08)))
    }
}

private enum SettingsDestination: String, CaseIterable, Identifiable {
    case blocked = "Blocked accounts", reports = "My reports", privacy = "Privacy Policy", terms = "Terms of Service",
         contact = "Contact Us", guidelines = "Community Guidelines", deletion = "Delete account"
    var id: Self { self }
    var icon: String {
        switch self {
        case .blocked: return "Blocked"
        case .privacy: return "Privacy"
        case .reports, .terms, .guidelines: return "Document"
        case .contact: return "Contact"
        case .deletion: return "DeletePink"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var selection: SettingsDestination?
    @State private var confirmDelete = false
    @State private var confirmLogout = false
    @State private var working = false

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(SettingsDestination.allCases) { item in
                        Button {
                            if item == .deletion {
                                if model.requireAccount() { confirmDelete = true }
                            } else { selection = item }
                        } label: {
                            HStack(spacing: 16) {
                                AssetIcon(item.icon, size: 22)
                                Text(item.rawValue)
                                Spacer()
                            }
                            .foregroundStyle(item == .deletion ? Color.pink : Color.primary)
                            .padding(.horizontal, 18).frame(minHeight: 55)
                            .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                    if model.userID != nil {
                        Button("Sign out") { confirmLogout = true }
                            .frame(maxWidth: .infinity, minHeight: 44).padding(.top, 12)
                    }
                }
                .buttonStyle(.plain).padding(18)
            }
        }
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .alert("Delete your Kili account?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete account", role: .destructive) { accountAction(delete: true) }
        } message: {
            if let account = model.userID {
                let name = model.person(account)?.name ?? "Kili member"
                let identifier = model.accountEmail ?? account.uuidString
                Text("\(name) (\(identifier)) will permanently lose access to Kili. Your profile, posts, messages and coin balance will be removed.")
            }
        }
        .alert("Sign out of Kili?", isPresented: $confirmLogout) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out") { accountAction(delete: false) }
        }
        .navigationDestination(item: $selection) { item in
            switch item {
            case .blocked: BlockedListView()
            case .reports: ReportHistoryView()
            case .privacy: LegalView(agreement: .privacy)
            case .terms: LegalView(agreement: .terms)
            case .contact: SupportView()
            case .guidelines: CommunityGuidelinesView()
            case .deletion: EmptyView()
            }
        }
    }

    private func accountAction(delete: Bool) {
        guard !working else { return }
        working = true
        model.perform {
            defer { working = false }
            if delete { try await model.deleteAccount() }
            else { try await model.signOut() }
        }
    }
}

private struct ReportHistoryView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var selection: ReportRecord?
    @State private var withdrawing: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if model.reports.isEmpty {
                    Text("No reports yet.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
                ForEach(model.reports) { report in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(report.kind).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(report.created_at, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(report.title).font(.headline)
                        Text(report.reason).font(.subheadline)
                        if let date = report.withdrawn_at {
                            Text("Withdrawn · \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("report.withdrawn.\(report.id.wire)")
                        } else {
                            Button("Withdraw report") { selection = report }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("report.withdraw.\(report.id.wire)")
                                .disabled(withdrawing != nil)
                        }
                    }
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    .contextMenu {
                        if report.withdrawn_at == nil {
                            Button("Withdraw report", role: .destructive) { selection = report }
                                .disabled(withdrawing != nil)
                        }
                    }
                }
            }.padding(18)
        }
        .background { Backdrop() }
        .navigationTitle("My reports").navigationBarTitleDisplayMode(.inline)
        .refreshable {
            do { try await model.refresh() }
            catch { model.alert(error.localizedDescription) }
        }
        .alert("Withdraw this report?", isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }), presenting: selection) { report in
            Button("Cancel", role: .cancel) {}
            Button("Withdraw report", role: .destructive) {
                guard withdrawing == nil else { return }
                withdrawing = report.id
                model.perform {
                    defer { withdrawing = nil }
                    try await model.withdrawReport(report)
                }
            }
        } message: { report in
            Text("The report for “\(report.title)” will be marked as withdrawn.")
        }
    }
}

private struct SupportView: View {
    @EnvironmentObject private var model: KiliModel
    @State private var message = ""
    @State private var submitting = false

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Your message").font(.headline)
                    TextField("How can we help?", text: $message, axis: .vertical)
                        .lineLimit(5...12).padding(14)
                        .background(.white, in: RoundedRectangle(cornerRadius: 15))
                    PrimaryButton(title: submitting ? "Sending…" : "Send message") {
                        guard model.requireAccount(), !submitting else { return }
                        let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !body.isEmpty else { model.alert("Enter a message for support."); return }
                        submitting = true
                        model.perform {
                            defer { submitting = false }
                            try await model.submitSupport(body)
                            message = ""
                            model.notice("Message received", "Your support request has been recorded.")
                        }
                    }
                    .disabled(submitting)
                }.padding(20)
            }
        }
        .navigationTitle("Contact Us").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CommunityGuidelinesView: View {
    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Share work you can publish").font(.title3.bold())
                    Text("Post your own videos or work you have permission to use. Respect people who choose to keep forwarding and downloads off.")
                    Text("Respect the people behind each post").font(.title3.bold())
                    Text("Keep comments, messages and calls free from harassment, threats, impersonation and sexual exploitation.")
                    Text("Speak up when something is wrong").font(.title3.bold())
                    Text("Use Report on the relevant post, comment, profile or message. Use Block to stop contact from an account.")
                }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 18)).padding(18)
            }
        }
        .navigationTitle("Community Guidelines").navigationBarTitleDisplayMode(.inline)
    }
}

