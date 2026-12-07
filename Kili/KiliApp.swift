import SwiftUI
import UIKit

@main
struct KiliApp: App {
    @StateObject private var model = KiliModel()
    var body: some Scene {
        WindowGroup {
            Group {
                switch model.entry {
                case .welcome, .returning: WelcomeView(returning: model.entry == .returning)
                case .account: NavigationStack { AccountView() }
                case .main: KiliTabs().id(model.userID)
                }
            }
            .preferredColorScheme(.light).tint(KiliStyle.violet)
            .environmentObject(model)
            .task(id:model.userID) { KiliPurchases.shared.attach(model) }
        }
    }
}

private enum KiliTab: String, CaseIterable {
    case Discover, Helper, Messages, Profile
    var title:String { self == .Helper ? "AI Helper" : rawValue }
}

private struct KiliTabs: View {
    @EnvironmentObject var model: KiliModel
    @Environment(\.scenePhase) private var phase
    @State private var selection = KiliTab.Discover
    var body: some View {
        TabView(selection:$selection) {
            ForEach(KiliTab.allCases,id:\.self) { tab in
                NavigationStack {
                    Group {
                        switch tab {
                        case .Discover: DiscoverView()
                        case .Helper: AssistantView()
                        case .Messages: MessagesView { selection = .Discover }
                        case .Profile: ProfileView()
                        }
                    }.safeAreaInset(edge:.bottom,spacing:0) { dock }
                }.toolbar(.hidden,for:.tabBar).tag(tab)
            }
        }
        .overlay { IncomingCallHost() }
        .task(id: model.userID.flatMap { model.person($0)?.avatar }) {
            guard let id = model.userID, let path = model.person(id)?.avatar else { return }
            _ = try? await model.portrait(path)
        }
        .onChange(of:phase) { _,newValue in
            if newValue == .active { model.perform { try await model.refresh() } }
        }
    }
    private var dock: some View {
        HStack(spacing:0) {
            ForEach(KiliTab.allCases,id:\.self) { tab in
                Button {
                    if (tab == .Messages || tab == .Profile) && !model.requireAccount() { return }
                    selection = tab
                } label: {
                    ZStack(alignment:.topTrailing) {
                        AssetIcon(tab.rawValue + (selection == tab ? "On" : "Off"),size:29)
                        let count = model.messages.filter { $0.person == model.userID && $0.read_at == nil }.count
                        if tab == .Messages && count > 0 {
                            Text(count > 99 ? "99+" : String(count)).font(.caption2.bold()).foregroundStyle(.white)
                                .padding(.horizontal,4).background(.pink,in:Capsule()).offset(x:10,y:-5)
                        }
                    }.frame(maxWidth:.infinity,minHeight:50)
                }.buttonStyle(.plain).accessibilityLabel(tab.title)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }.padding(.top,4).background(.white,in:UnevenRoundedRectangle(topLeadingRadius:22,topTrailingRadius:22))
        .background(alignment:.bottom) { Color.white.frame(height:25).offset(y:23) }
    }
}

enum KiliStyle {
    static let violet = Color(red:0.42,green:0.28,blue:0.96)
    static let gradient = LinearGradient(colors:[violet,Color(red:0.50,green:0.48,blue:1),Color(red:0.64,green:0.42,blue:0.97)],startPoint:.bottomLeading,endPoint:.topTrailing)
}
struct Backdrop: View {
    var body: some View { GeometryReader { box in
        Image("Pastel").resizable().scaledToFill().frame(width:box.size.width,height:box.size.height).clipped()
    }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
}
struct AssetIcon: View {
    let name:String
    let size:CGFloat
    init(_ name:String,size:CGFloat = 24) { self.name = name; self.size = size }
    var body: some View { Image(name).renderingMode(.original).resizable().scaledToFit().frame(width:size,height:size).accessibilityHidden(true) }
}
struct PrimaryButton: View {
    let title:String
    let action:() -> Void
    var body: some View {
        Button(action:action) {
            Text(title).font(.headline).foregroundStyle(.white).frame(maxWidth:.infinity,minHeight:50)
                .background(KiliStyle.gradient,in:Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}
struct ProfilePortrait<Content: View>: View {
    let path: String?
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @EnvironmentObject private var model: KiliModel
    @State private var result: (path: String, phase: AsyncImagePhase)?

    private var phase: AsyncImagePhase {
        guard let path else { return .empty }
        if let image = model.cachedPortrait(path) { return .success(Image(uiImage: image)) }
        if let result, result.path == path { return result.phase }
        return .empty
    }

    var body: some View {
        content(phase)
            .task(id: path) {
                guard let path else { result = nil; return }
                do {
                    let image = try await model.portrait(path)
                    try Task.checkCancellation()
                    result = (path, .success(Image(uiImage: image)))
                } catch {
                    guard !Task.isCancelled, !(error is CancellationError) else { return }
                    result = (path, .failure(error))
                    model.alert(error.localizedDescription)
                }
            }
    }
}

struct PersonAvatar: View {
    let person: Person?
    let size: CGFloat

    var body: some View {
        ProfilePortrait(path: person?.avatar) { phase in
            AvatarFace(person: person, size: size, image: phase.image)
        }
    }
}

struct AvatarFace: View {
    let person: Person?
    let size: CGFloat
    let image: Image?

    var body: some View {
        ZStack {
            if let image { image.resizable().scaledToFill() }
            else if person?.editorial == true { Image("BrandMark").resizable().scaledToFill() }
            else {
                KiliStyle.gradient
                Text(person.map { String($0.name.prefix(1)) } ?? "")
                    .font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
}
