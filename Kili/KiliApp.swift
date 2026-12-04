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
                        case .Messages: MessagesView()
                        case .Profile: ProfileView()
                        }
                    }.safeAreaInset(edge:.bottom,spacing:0) { dock }
                }.toolbar(.hidden,for:.tabBar).tag(tab)
            }
        }
        .overlay { IncomingCallHost() }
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
struct PersonAvatar: View {
    @EnvironmentObject private var model: KiliModel
    let person:Person?
    let size:CGFloat
    @State private var image:UIImage?
    var body: some View {
        ZStack {
            if let image { Image(uiImage:image).resizable().scaledToFill() }
            else if person?.editorial == true { Image("BrandMark").resizable().scaledToFill() }
            else {
                KiliStyle.gradient
                Text(person.map { String($0.name.prefix(1)) } ?? "").font(.system(size:size*0.4,weight:.semibold)).foregroundStyle(.white)
            }
        }.frame(width:size,height:size).clipShape(Circle()).accessibilityHidden(true)
        .task(id:person?.avatar) {
            image = nil
            guard let path = person?.avatar else { return }
            do {
                let url = try await model.imageURL(path)
                let (bytes,response) = try await URLSession.shared.data(from:url)
                guard (response as? HTTPURLResponse)?.statusCode == 200, let photo = UIImage(data:bytes) else {
                    throw KiliFailure("The profile picture could not be loaded.")
                }
                try Task.checkCancellation()
                image = photo
            } catch { if !Task.isCancelled { model.alert(error.localizedDescription) } }
        }
    }
}

