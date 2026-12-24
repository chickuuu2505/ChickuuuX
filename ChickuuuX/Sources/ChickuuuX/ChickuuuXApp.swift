import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@main
struct ChickuuuXApp: App {
    init() {
        AppFont.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.font, AppFont.font(17))
        }
    }
}

struct ContentView: View {
    @State private var message = ""
    @State private var showsSettings = false
    @StateObject private var chat = ChatStore()

    private var isChatting: Bool { !chat.messages.isEmpty }
    private var draft: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        guard !draft.isEmpty, !chat.isReplying else { return }
        chat.send(draft, model: model == .geminiPro ? "gemini" : "openrouter")
        message = ""
    }
    @State private var model = ModelChoice.geminiPro
    @State private var mode = "Chat"
    @State private var showsMoreIdeas = false
    @Namespace private var modeSelection
    @FocusState private var isInputFocused: Bool
    /// Keyboard height above the bottom safe area; zero when closed.
    @State private var keyboardLift: CGFloat = 0

    private var isKeyboardOpen: Bool { keyboardLift > 0 }

    /// The spring that matches the system keyboard's own motion.
    private let keyboardAnimation = Animation.interpolatingSpring(
        mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0
    )

    var body: some View {
        ZStack(alignment: .bottom) {
            AmbientBottomGlow(isKeyboardOpen: isKeyboardOpen || isChatting)
                .opacity(isChatting ? 0 : 1)
                .animation(.easeOut(duration: 0.4), value: isChatting)

            // Keyboard closed: the text is centred on the whole screen.
            // Keyboard open: the logo + text pair is centred above the input bar.
            greeting
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(y: greetingOffset)
                // The greeting gives way to the suggestions while typing.
                .opacity(isKeyboardOpen || isChatting ? 0 : 1)
                .accessibilityHidden(isKeyboardOpen || isChatting)

            // Blue fade behind the top buttons; messages dissolve into it.
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.09, green: 0.15, blue: 0.39), location: 0),
                    .init(color: Color(red: 0.09, green: 0.15, blue: 0.39).opacity(0.7), location: 0.4),
                    .init(color: Color(red: 0.09, green: 0.15, blue: 0.39).opacity(0.25), location: 0.72),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 170)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .opacity(isChatting ? 1 : 0)
            .animation(.easeInOut(duration: 0.4), value: isChatting)

            // One scroll view for the whole chat, with the bars laid over it,
            // so messages fade out under them instead of being clipped.
            ChatView(chat: chat)
                .softEdgeBars(top: { topControls }) {
                    VStack(spacing: 0) {
                        if !isChatting {
                            suggestions
                                .padding(.bottom, 18)
                                .transition(.opacity)
                        }

                        modePicker
                            .padding(.bottom, 12)

                        inputBar
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                }

        }
        // iOS moves the content above the keyboard. This only tracks whether
        // it is open, using a matching animation.
        .onReceive(
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
        ) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let overlap = UIScreen.main.bounds.height - frame.minY
            withAnimation(keyboardAnimation) {
                keyboardLift = max(overlap - windowSafeInsets.bottom, 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            isInputFocused = false
        }
    }

    /// Vertical offset for the greeting, relative to the safe-area centre.
    private var greetingOffset: CGFloat {
        if isKeyboardOpen {
            // Native keyboard avoidance centres the greeting in the region
            // above the keyboard. Nudge it down so the logo + text block is
            // centred between the top bar and the input bar.
            return 8
        }
        // Compensate for the unequal top/bottom safe-area insets so the text
        // lands on the physical centre of the screen.
        let insets = windowSafeInsets
        // Then raise it above centre, where Gemini places its greeting.
        return (insets.bottom - insets.top) / 2 - UIScreen.main.bounds.height * 0.08
    }

    private var windowSafeInsets: UIEdgeInsets {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        if let window = windows.first(where: \.isKeyWindow) ?? windows.first {
            return window.safeAreaInsets
        }
        #endif
        return .zero
    }

    // Only the text takes part in centring. The logo hangs above it.
    private var greeting: some View {
        Text("What's Next, Chickuuu?")
            .font(AppFont.font(30))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .overlay(alignment: .top) {
                logo
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 62)
                    .alignmentGuide(.top) { $0[.bottom] + 22 }
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 24)
    }

    /// Loads `CXLogo.png` straight from the app bundle's root resources.
    /// (SwiftUI's `Image("CXLogo")` only looks in asset catalogs, so it
    /// couldn't see the loose PNG copied by `xtool.yml`.)
    private var logo: Image { bundleImage("CXLogo") }

    private func bundleImage(_ name: String) -> Image {
        #if canImport(UIKit)
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Resources")
        if let url, let uiImage = UIImage(contentsOfFile: url.path) {
            return Image(uiImage: uiImage)
        }
        #endif
        return Image(name)
    }

    private var topControls: some View {
        HStack {
            menuButton
            modelMenu
                .padding(.leading, 12)
            Spacer()
            if isChatting {
                Button {
                    chat.clear()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .glassCircle()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat")
                .transition(.scale.combined(with: .opacity))
            }
            profileButton
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var modelMenu: some View {
        Menu {
            Picker("Model", selection: $model) {
                ForEach(ModelChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        } label: {
            HStack(spacing: 6) {
                (Text(model.name).foregroundColor(.white)
                    + Text(" \(model.suffix)").foregroundColor(Color(white: 0.55)))
                    .font(AppFont.font(18, .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model, \(model.title)")
    }

    private var menuButton: some View {
        Button {
        } label: {
            VStack(spacing: 6.5) {
                Capsule()
                    .frame(width: 20, height: 1.2)
                Capsule()
                    .frame(width: 20, height: 1.2)
            }
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .contentShape(Circle())
            .glassCircle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Menu")
    }

    private var profileButton: some View {
        Button {
            showsSettings = true
        } label: {
            // Glass ring around a black disc carrying the signature.
            Circle()
                .fill(.black)
                .frame(width: 35, height: 35)
                .overlay {
                    bundleImage("Signature")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 25)
                }
                .frame(width: 46, height: 46)
                .contentShape(Circle())
                .glassCircle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile")
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }

    private var suggestions: some View {
        var ideas = [
            ("arrow.turn.down.right", "Write my 2027 goals"),
            ("checklist", "Review code for performance"),
            ("folder", "PDF shortcuts for spreadsheets"),
        ]
        if showsMoreIdeas {
            ideas.append(("lightbulb", "Plan my week"))
        }

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(ideas, id: \.1) { icon, title in
                ideaRow(icon: icon, title: title) {
                    message = title
                    isInputFocused = true
                }
            }

            ideaRow(
                icon: showsMoreIdeas ? "chevron.up" : "chevron.down",
                title: showsMoreIdeas ? "Fewer ideas" : "More ideas"
            ) {
                withAnimation(.snappy) { showsMoreIdeas.toggle() }
            }
            .opacity(0.55)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ideaRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 22) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .frame(width: 24)
                Text(title)
                    .font(AppFont.font(16))
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach(["Chat", "Work"], id: \.self) { item in
                Button {
                    withAnimation(.snappy(duration: 0.28)) { mode = item }
                } label: {
                    Text(item)
                        .font(AppFont.font(15, .medium))
                        .foregroundStyle(.white)
                        .frame(width: 66, height: 36)
                        .background {
                            if mode == item {
                                Capsule()
                                    .fill(.black)
                                    .matchedGeometryEffect(id: "mode", in: modeSelection)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white.opacity(0.16), in: Capsule())
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var inputBar: some View {
        let bar = HStack(spacing: 8) {
            Button {
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18.9, weight: .medium))
                    .frame(width: 27, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Add")

            TextField("Ask ChickuuuX", text: $message)
                .textFieldStyle(.plain)
                .font(AppFont.font(17))
                .focused($isInputFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .frame(minHeight: 40)
                .contentShape(Rectangle())

            Button {
            } label: {
                MicIcon()
                    .frame(width: 25.2, height: 25.2)
                    .frame(width: 27, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Voice input")

            Button {
                if chat.isReplying { chat.stop() } else { send() }
            } label: {
                ZStack {
                    if chat.isReplying || !draft.isEmpty {
                        Image(systemName: chat.isReplying ? "stop.fill" : "arrow.up")
                            .font(.system(size: 18, weight: .semibold))
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        VoiceOverIcon()
                            .frame(width: 22, height: 22)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 40, height: 40)
                .background(Color(red: 0.09, green: 0.15, blue: 0.39), in: Circle())
                .contentShape(Circle())
                .animation(.snappy(duration: 0.25), value: draft.isEmpty)
                .animation(.snappy(duration: 0.25), value: chat.isReplying)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel(chat.isReplying ? "Stop" : draft.isEmpty ? "Voice chat" : "Send")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8.5)
        .padding(.vertical, 13.5)
        // A tap anywhere on the bar opens the keyboard. The bar's own buttons
        // still take their taps.
        .contentShape(Capsule())
        .onTapGesture {
            isInputFocused = true
        }

        if #available(iOS 26.0, *) {
            bar
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            bar
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                }
        }
    }
}

private enum ModelChoice: CaseIterable, Identifiable {
    case openRouter, geminiPro

    var id: Self { self }
    var name: String { self == .openRouter ? "OpenRouter" : "Gemini" }
    var suffix: String { self == .openRouter ? "Auto" : "Pro" }
    var title: String { "\(name) \(suffix)" }
}

private extension View {
    /// Apple's soft scroll edge effect (iOS 26) under the top and bottom bars.
    @ViewBuilder
    func softEdgeBars<Top: View, Bottom: View>(
        @ViewBuilder top: () -> Top,
        @ViewBuilder bottom: () -> Bottom
    ) -> some View {
        if #available(iOS 26.0, *) {
            self
                .safeAreaBar(edge: .top, spacing: 0, content: top)
                .safeAreaBar(edge: .bottom, spacing: 0, content: bottom)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            self
                .safeAreaInset(edge: .top, spacing: 0, content: top)
                .safeAreaInset(edge: .bottom, spacing: 0, content: bottom)
        }
    }


    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                }
        }
    }
}
