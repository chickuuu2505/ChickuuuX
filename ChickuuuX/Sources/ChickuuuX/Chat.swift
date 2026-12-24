import SwiftUI

enum AppConfig {
    // Gemini Pro -> the VPS browser bridge (gemini.google.com).
    static let bridgeServer = "https://3000-agrknvpz4xvkxfnk6dm5xhhcte.instabox.tech"
    // OpenRouter -> OpenRouter via the Vercel function.
    static let openRouterServer = "https://chickuuux.vercel.app"

    static let appSecret: String = {
        let url = Bundle.main.url(forResource: "AppSecret", withExtension: "txt")
            ?? Bundle.main.url(forResource: "AppSecret", withExtension: "txt", subdirectory: "Resources")
        guard let url, let value = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var failed = false
}

@MainActor
final class ChatStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isReplying = false
    private var task: Task<Void, Never>?

    func send(_ text: String, model: String) {
        let history = messages.filter { !$0.failed && !$0.text.isEmpty }
            .map { ["role": $0.isUser ? "user" : "assistant", "text": $0.text] }
            + [["role": "user", "text": text]]
        let reply = ChatMessage(isUser: false, text: "")
        withAnimation(.spring(duration: 0.4, bounce: 0.2)) {
            messages.append(ChatMessage(isUser: true, text: text))
            messages.append(reply)
        }
        isReplying = true
        task = Task {
            do {
                try await stream(history, model: model, into: reply.id)
            } catch {
                if !Task.isCancelled { update(reply.id) { $0.text = error.localizedDescription; $0.failed = true } }
            }
            // A stopped reply must not reset the state of a newer one.
            if !Task.isCancelled { isReplying = false }
        }
    }

    func stop() {
        task?.cancel()
        isReplying = false
        messages.removeAll { !$0.isUser && $0.text.isEmpty }
    }

    func clear() {
        stop()
        withAnimation { messages = [] }
    }

    private func update(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func stream(_ history: [[String: String]], model: String, into id: UUID) async throws {
        let server = model == "openrouter"
            ? AppConfig.openRouterServer
            : (UserDefaults.standard.string(forKey: "serverURL") ?? AppConfig.bridgeServer)
        guard let url = URL(string: server + "/api/chat") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.appSecret, forHTTPHeaderField: "x-app-secret")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "messages": history])

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw NSError(domain: "Chat", code: status, userInfo: [NSLocalizedDescriptionKey:
                status == 401 ? "Couldn't connect. Please try again." : "Server error \(status)."])
        }
        struct Piece: Decodable { let t: String }
        for try await line in bytes.lines {
            guard let piece = try? JSONDecoder().decode(Piece.self, from: Data(line.utf8)) else { continue }
            withAnimation(.easeOut(duration: 0.18)) { update(id) { $0.text += piece.t } }
        }
    }
}

struct ChatView: View {
    @ObservedObject var chat: ChatStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(chat.messages) { message in
                        row(message)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .onChange(of: chat.messages) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func row(_ message: ChatMessage) -> some View {
        if message.isUser {
            Text(message.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(red: 0.09, green: 0.15, blue: 0.39), in: RoundedRectangle(cornerRadius: 20))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        } else if message.text.isEmpty {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .frame(width: 8, height: 8)
                        .phaseAnimator([0.25, 1.0]) { dot, level in
                            dot.opacity(level).scaleEffect(0.7 + 0.3 * level)
                        } animation: { _ in .easeInOut(duration: 0.5).delay(Double(index) * 0.12) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            MarkdownText(message.text)
                .foregroundStyle(message.failed ? Color.red : .white)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Renders an assistant reply as rich text: headings, bullet/numbered lists,
/// bold/italic, inline code, links, quotes, code blocks.
struct MarkdownText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        if let attributed = try? AttributedString(markdown: normalized, options: .init(
            allowsExtendedAttributes: true,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )) {
            Text(attributed)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Markdown needs a blank line before a list, and Gemini often puts
    /// a single newline between paragraphs/lists. Normalise that so
    /// bullets and numbered lists render as lists.
    private var normalized: String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var out: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isList = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ")
                || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("• ")
                || trimmed.range(of: #"^\d+[\.\)]\s"#, options: .regularExpression) != nil
            if isList, let prev = out.last, !prev.isEmpty,
               !(prev.trimmingCharacters(in: .whitespaces).hasPrefix("- ") || prev.trimmingCharacters(in: .whitespaces).hasPrefix("* ")),
               prev.range(of: #"^\s*\d+[\.\)]\s"#, options: .regularExpression) == nil {
                out.append("")
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }
}

struct SettingsView: View {
    @AppStorage("serverURL") private var server = AppConfig.bridgeServer

    var body: some View {
        Form {
            Section("Server address") {
                TextField("https://…", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .presentationDetents([.medium])
    }
}
