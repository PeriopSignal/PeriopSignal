import SwiftUI

/// More → Account. Shown only once reference.json has the account set up.
struct AccountCard: View {
    @Environment(AccountStore.self) private var account
    @State private var confirmDelete = false

    var body: some View {
        if account.config?.usable == true {
            SettingsCard(title: "Account", info: "Saved papers, notes, read marks and starred tools, in the app and on the website. Use the same button on both. Your patients and case log stay on this phone.") {
                if let p = account.provider {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.icloud").foregroundStyle(PS.green)
                        Text("Signed in with " + p.name).font(PS.sys(size: 15)).foregroundStyle(PS.fg)
                        Spacer(minLength: 0)
                        if account.busy { ProgressView().controlSize(.small) }
                    }
                    HStack(spacing: 10) {
                        Button("Sync now") { Task { await account.sync() } }.buttonStyle(GhostButtonStyle())
                        Button("Sign out") { account.signOut() }.buttonStyle(GhostButtonStyle())
                        Button { confirmDelete = true } label: { Text("Delete").foregroundStyle(PS.red) }.buttonStyle(GhostButtonStyle())
                            .accessibilityLabel("Delete account")
                    }
                } else {
                    Text("Sync with the website").font(PS.sys(size: 14)).foregroundStyle(PS.fg2)
                    button("Sign in with Apple", icon: "apple.logo", .apple)
                    if account.config?.googleClientID?.isEmpty == false { button("Sign in with Google", icon: nil, .google) }
                }
                if !account.status.isEmpty { Text(account.status).font(PS.sys(size: 12.5)).foregroundStyle(PS.fg3) }
            }
            .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) { Task { await account.deleteAccount() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Everything synced to it is removed. What is on this phone stays. You sign in once more to confirm.") }
        }
    }

    private func button(_ title: String, icon: String?, _ p: AccountStore.Provider) -> some View {
        Button { Task { await account.signIn(p) } } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .medium)) }
                Text(title).font(.system(size: 17, weight: .medium))
            }
            .foregroundStyle(p == .apple ? PS.bg : PS.fg)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(p == .apple ? PS.fg : PS.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(account.busy)
    }
}

/// Keeps the account in step with the lists: after a change and each time the app comes to the front.
struct AccountWatch: ViewModifier {
    @Environment(AccountStore.self) private var account
    @Environment(ReferenceStore.self) private var refs
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: refs.bundle?.account, initial: true) { _, c in
                #if DEBUG
                // Screenshot runs: -ps.account.debug 1 shows the card without an account set up.
                if LaunchSeed.bool("ps.account.debug") { account.config = AccountConfig(apiKey: "debug", projectId: "debug", appleSignIn: true, googleClientID: "debug"); return }
                #endif
                account.config = c
                Task { await account.sync() }
            }
            .onChange(of: account.here) { _, _ in account.changed() }
            .onChange(of: phase) { _, p in if p == .active { Task { await account.sync() } } }
    }
}
