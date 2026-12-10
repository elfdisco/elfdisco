import SwiftUI
import AppKit

/// What the panel is showing right now. Owned by the status-item controller, so a link dropped on the
/// icon or found on the clipboard can be put into the field before the panel appears.
@MainActor @Observable
final class PanelState {
    var destination = ""
    var name = ""
    var nameStatus: SlugStatus?
    var error: String?
    var busy = false
    var clipboard: Clipboard.Peek = .none
    /// bumps whenever the panel opens, so the view re-focuses the right field
    var openCount = 0

    func reset() { destination = ""; name = ""; nameStatus = nil; error = nil; busy = false }
}

struct PanelView: View {
    @Bindable var state: PanelState
    let model: AppModel
    let actions: PanelActions

    var body: some View {
        Group {
            switch model.status {
            case .starting: ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            case .signedOut: SignInView(model: model)
            case .noAccess: NoAccessView(model: model, actions: actions)
            case .offline: FailedView(title: "Waiting for a connection", message: "Your links will appear as soon as elfdisco can be reached.", model: model, actions: actions)
            case .failed(let msg): FailedView(title: "Couldn't load your links", message: msg, model: model, actions: actions)
            case .ready: ReadyView(state: state, model: model, actions: actions)
            }
        }
        .frame(width: 340)
    }
}

struct PanelActions {
    let shorten: () -> Void
    let pasteFromClipboard: () -> Void
    let copy: (ShortLink) -> Void
    let openDashboard: (ShortLink?) -> Void
    let openSettings: () -> Void
    let quit: () -> Void
}

// MARK: - Signed in

private struct ReadyView: View {
    @Bindable var state: PanelState
    let model: AppModel
    let actions: PanelActions
    @FocusState private var focus: Field?
    enum Field { case destination, name }

    var body: some View {
        VStack(spacing: 0) {
            composer.padding(12)
            Divider()
            recents
            Divider()
            Footer(model: model, actions: actions)
        }
        .onAppear(perform: placeFocus)
        .onChange(of: state.openCount) { placeFocus() }
    }

    private func placeFocus() {
        focus = state.destination.isEmpty ? .destination : (model.canChooseName ? .name : nil)
    }

    private var canSubmit: Bool {
        !state.busy && !state.destination.trimmingCharacters(in: .whitespaces).isEmpty && state.nameStatus?.ok != false
    }

    @ViewBuilder private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Paste a link", text: $state.destination)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .destination)
                    .onSubmit(submit)
                if state.destination.isEmpty, state.clipboard != .none {
                    Button(action: actions.pasteFromClipboard) {
                        Label("Use clipboard", systemImage: "doc.on.clipboard").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderless).controlSize(.small)
                    .help("Use the link on the clipboard")
                } else if !state.destination.isEmpty {
                    Button { state.destination = ""; state.error = nil; focus = .destination } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain).help("Clear")
                }
            }
            .fieldBox(focused: focus == .destination)

            if model.canChooseName {
                HStack(spacing: 0) {
                    Text("\(model.defaultHost)/").foregroundStyle(.secondary)
                    TextField("random", text: $state.name)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .name)
                        .onSubmit(submit)
                        .onChange(of: state.name) { _, v in
                            let t = AppModel.tidyName(v)
                            if t != v { state.name = t }
                            state.error = nil
                        }
                }
                .fieldBox(focused: focus == .name)
                .task(id: state.name) { await checkName() }
            }

            if let e = state.error {
                Label(e, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let s = state.nameStatus, !state.name.isEmpty {
                Label(s.ok ? "Available" : s.message, systemImage: s.ok ? "checkmark" : "xmark")
                    .foregroundStyle(s.ok ? .green : .red).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: submit) {
                HStack(spacing: 6) {
                    if state.busy { ProgressView().controlSize(.small) }
                    Text(state.busy ? "Shortening…" : "Shorten and copy")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)

            if let left = model.account?.linksLeft {
                Text(left == 0 ? "This month's links are used up" : "\(left) link\(left == 1 ? "" : "s") left this month")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func submit() { if canSubmit { actions.shorten() } }

    private func checkName() async {
        let v = state.name
        guard !v.isEmpty else { state.nameStatus = nil; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let s = await model.slugStatus(v), state.name == v else { return }
        state.nameStatus = s
    }

    @ViewBuilder private var recents: some View {
        if model.recents.isEmpty {
            Text("Nothing shortened yet").foregroundStyle(.secondary).font(.callout)
                .frame(maxWidth: .infinity).padding(.vertical, 22)
        } else {
            VStack(spacing: 0) {
                ForEach(model.recents) { link in
                    RecentRow(link: link, model: model, actions: actions)
                }
            }
            .padding(5)
        }
    }
}

private struct RecentRow: View {
    let link: ShortLink
    let model: AppModel
    let actions: PanelActions
    @State private var hover = false
    @State private var copied = false

    var body: some View {
        Button {
            actions.copy(link)
            withAnimation(.easeOut(duration: 0.15)) { copied = true }
            Task { try? await Task.sleep(for: .seconds(1.4)); withAnimation { copied = false } }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 0) {
                        Text("\(model.host(of: link))/").foregroundStyle(.secondary)
                        Text(link.slug).foregroundStyle(link.isActive ? Color.accentColor : .secondary).fontWeight(.medium)
                        if !link.isActive {
                            Text("OFF").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 4).overlay(RoundedRectangle(cornerRadius: 3).stroke(.quaternary))
                                .padding(.leading, 6)
                        }
                    }
                    .lineLimit(1)
                    Text(link.title ?? Self.pretty(link.destination))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if copied {
                    Label("Copied", systemImage: "checkmark").font(.caption.weight(.medium)).foregroundStyle(.green)
                        .transition(.opacity)
                } else if hover {
                    Image(systemName: "doc.on.doc").foregroundStyle(.secondary).transition(.opacity)
                } else {
                    Text("\(link.clickCount)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .help("\(link.clickCount) click\(link.clickCount == 1 ? "" : "s")")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(model.justMade == link.id ? Color.accentColor.opacity(0.14) : hover ? Color.primary.opacity(0.07) : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Copy \(model.shortLabel(link))")
        .contextMenu {
            Button("Copy Short Link") { actions.copy(link) }
            Button("Copy Original Address") { Clipboard.write(link.destination) }
            Divider()
            Button("Open Original Address") { if let u = URL(string: link.destination) { NSWorkspace.shared.open(u) } }
            Button("Stats and Editing…") { actions.openDashboard(link) }
        }
    }

    static func pretty(_ d: String) -> String {
        d.replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression)
            .replacingOccurrences(of: "/$", with: "", options: .regularExpression)
    }
}

private struct Footer: View {
    let model: AppModel
    let actions: PanelActions

    var body: some View {
        HStack {
            Button("Open Dashboard") { actions.openDashboard(nil) }
                .buttonStyle(.borderless)
            Spacer()
            Menu {
                if let e = model.email { Text(e) }
                Button("Settings…") { actions.openSettings() }.keyboardShortcut(",")
                Divider()
                Button("Sign Out") { Task { await model.signOut() } }
                Button("Quit elfdisco Links") { actions.quit() }.keyboardShortcut("q")
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Settings")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background {   // menu items' shortcuts only work while the menu is open, so mirror them here
            Button("", action: actions.openSettings).keyboardShortcut(",").hidden()
            Button("", action: actions.quit).keyboardShortcut("q").hidden()
        }
    }
}

// MARK: - Other states

private struct SignInView: View {
    let model: AppModel
    @State private var email = ""
    @State private var password = ""
    @State private var openAtLogin = true
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to elfdisco").font(.headline)
            TextField("Email", text: $email).textContentType(.username)
                .textFieldStyle(.plain).fieldBox(focused: focus == 0).focused($focus, equals: 0)
                .onSubmit { focus = 1 }
            SecureField("Password", text: $password).textContentType(.password)
                .textFieldStyle(.plain).fieldBox(focused: focus == 1).focused($focus, equals: 1)
                .onSubmit(go)
            Toggle("Open at login", isOn: $openAtLogin).toggleStyle(.checkbox)
            if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout) }
            Button(action: go) {
                HStack(spacing: 6) {
                    if busy { ProgressView().controlSize(.small) }
                    Text(busy ? "Signing in…" : "Sign In")
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            .disabled(busy || email.isEmpty || password.isEmpty)
            HStack {
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .onAppear { focus = 0 }
    }

    private func go() {
        guard !busy, !email.isEmpty, !password.isEmpty else { return }
        busy = true; error = nil
        Task {
            do { try await model.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password, openAtLogin: openAtLogin) }
            catch { self.error = LinksError(error).message; busy = false }
        }
    }
}

private struct NoAccessView: View {
    let model: AppModel
    let actions: PanelActions
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Short links aren't switched on").font(.headline)
            Text("for \(model.email ?? "this account")").foregroundStyle(.secondary)
            HStack {
                Button("Sign Out") { Task { await model.signOut() } }
                Spacer()
                Button("Quit") { actions.quit() }.buttonStyle(.borderless)
            }
        }
        .padding(14)
    }
}

private struct FailedView: View {
    let title: String
    let message: String
    let model: AppModel
    let actions: PanelActions
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Try Again") { Task { await model.refresh() } }.keyboardShortcut(.defaultAction)
                Spacer()
                Button("Quit") { actions.quit() }.buttonStyle(.borderless)
            }
        }
        .padding(14)
    }
}

// MARK: - Styling

extension View {
    /// A text field box that sits well inside a popover, in light and dark.
    func fieldBox(focused: Bool) -> some View {
        self
            .padding(.horizontal, 9).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .strokeBorder(focused ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: focused ? 2 : 1))
    }
}
