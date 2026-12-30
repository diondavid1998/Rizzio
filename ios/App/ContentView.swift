import SwiftUI

/// Which tab is showing, so one screen can send you to another ("Mark how 3 chats went" opens Chats → Waiting).
final class AppRouter: ObservableObject {
    enum Tab: Hashable { case home, chats, profile, you }
    @Published var tab: Tab = .home
    @Published var chatsFilter: ChatsFilter = .all

    func openChats(_ filter: ChatsFilter) {
        chatsFilter = filter
        tab = .chats
    }
}

struct ContentView: View {
    @StateObject private var router = AppRouter()
    @AppStorage("onboarded") private var onboarded = false
    @State private var showOnboarding = false

    var body: some View {
        TabView(selection: $router.tab) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppRouter.Tab.home)
            ChatsView()
                .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
                .tag(AppRouter.Tab.chats)
            ProfileView()
                .tabItem { Label("Profile", systemImage: "person.crop.square") }
                .tag(AppRouter.Tab.profile)
            YouView()
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(AppRouter.Tab.you)
        }
        .environmentObject(router)
        .onAppear {
            if !onboarded {
                if OnboardingView.isNeeded { showOnboarding = true } else { onboarded = true }
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                onboarded = true
                showOnboarding = false
            }
            .tint(Theme.accent)
        }
    }
}

/// A reply you can tap to copy (Test drive). Long-press to save it to your best lines.
struct ReplyRow: View {
    let reply: Reply
    var onCopy: () -> Void = {}
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = reply.text
            Haptics.success()
            onCopy()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
        } label: {
            VStack(alignment: .trailing, spacing: 4) {
                MineBubble(text: reply.text)
                Text(copied ? "Copied" : reply.angle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(copied ? Theme.good : Theme.muted)
                    .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                Task { try? await RizzAPI.addLine(reply.text) }
            } label: {
                Label("Save to my best lines", systemImage: "star")
            }
        }
    }
}
