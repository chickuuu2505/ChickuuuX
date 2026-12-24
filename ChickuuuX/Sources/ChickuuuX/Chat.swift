import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum AppConfig {
    // DeepSeek Flash via the Vercel function.
    static let server = "https://chickuuux.vercel.app"

    static let appSecret: String = {
        let url = Bundle.main.url(forResource: "AppSecret", withExtension: "txt")
            ?? Bundle.main.url(forResource: "AppSecret", withExtension: "txt", subdirectory: "Resources")
        guard let url, let value = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }()
}

struct WebImage: Identifiable, Equatable {
    let id = UUID()
    let url: String
    let thumb: String
    let title: String
    let page: String
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var failed = false
    var images: [WebImage] = []
    var followUps: [String] = []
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

    private func messageFollowUps(_ id: UUID) -> [String] {
        messages.first(where: { $0.id == id })?.followUps ?? []
    }

    private func stream(_ history: [[String: String]], model: String, into id: UUID) async throws {
        guard let url = URL(string: AppConfig.server + "/api/chat") else { throw URLError(.badURL) }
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
        struct ImagePiece: Decodable {
            let i: String
            let thumb: String?
            let title: String?
            let page: String?
        }
        struct FollowUpPiece: Decodable { let f: String }
        // Show whole paragraphs, each fading in, rather than a typing effect.
        var pending = ""
        func show(_ part: Substring) {
            withAnimation(.easeIn(duration: 0.5)) { update(id) { $0.text += part } }
        }
        for try await line in bytes.lines {
            let data = Data(line.utf8)
            if let piece = try? JSONDecoder().decode(Piece.self, from: data) {
                pending += piece.t
                if let gap = pending.range(of: "\n\n", options: .backwards) {
                    show(pending[..<gap.upperBound])
                    pending.removeSubrange(..<gap.upperBound)
                }
            } else if let image = try? JSONDecoder().decode(ImagePiece.self, from: data) {
                update(id) { $0.images.append(WebImage(url: image.i, thumb: image.thumb ?? image.i, title: image.title ?? "", page: image.page ?? "")) }
            } else if let followUp = try? JSONDecoder().decode(FollowUpPiece.self, from: data) {
                if !messageFollowUps(id).contains(followUp.f) {
                    update(id) { $0.followUps.append(followUp.f) }
                }
            }
        }
        try Task.checkCancellation()
        if !pending.isEmpty { show(pending[...]) }
    }
}

struct ChatView: View {
    @ObservedObject var chat: ChatStore
    var onAsk: ((String) -> Void)? = nil

    /// Follow-ups belong to the latest reply only.
    private var lastAssistantID: UUID? {
        chat.messages.last(where: { !$0.isUser })?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(chat.messages) { message in
                        row(message)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        if !message.isUser, !message.followUps.isEmpty, message.id == lastAssistantID {
                            followUps(message.followUps)
                                .transition(.opacity)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            // Scroll only when a question is sent. Arriving text never moves the view.
            .onChange(of: chat.messages.count) {
                guard let question = chat.messages.last(where: { $0.isUser }) else { return }
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(question.id, anchor: .top) }
            }
        }
    }

    /// Tappable follow-up chips: tapping sends that question as the next message.
    private func followUps(_ questions: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(questions, id: \.self) { question in
                Button {
                    onAsk?(question)
                } label: {
                    HStack(spacing: 8) {
                        Text(question)
                            .font(AppFont.font(15))
                            .foregroundStyle(.white.opacity(0.92))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.16), lineWidth: 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        } else if message.text.isEmpty && message.images.isEmpty {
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
            VStack(alignment: .leading, spacing: 12) {
                if !message.text.isEmpty {
                    MarkdownText(message.text)
                        .foregroundStyle(message.failed ? Color.red : .white)
                        .textSelection(.enabled)
                        .transition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !message.images.isEmpty {
                    ImageResults(images: message.images)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A grid of web images returned alongside an assistant reply.
struct ImageResults: View {
    let images: [WebImage]

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(images) { image in
                WebImageCell(image: image)
            }
        }
    }
}

struct WebImageCell: View {
    let image: WebImage

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: URL(string: image.thumb)) { phase in
                switch phase {
                case .success(let loaded):
                    loaded.resizable().scaledToFill()
                case .failure:
                    Color.white.opacity(0.08)
                        .overlay { Image(systemName: "photo").foregroundStyle(.white.opacity(0.4)) }
                default:
                    Color.white.opacity(0.06)
                        .overlay { ProgressView().tint(.white.opacity(0.6)) }
                }
            }
            .frame(height: 132)
            .frame(maxWidth: .infinity)
            .clipped()

            if !image.title.isEmpty {
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    .frame(height: 52)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                Text(image.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }
        }
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture {
            if let url = URL(string: image.page.isEmpty ? image.url : image.page) {
                UIApplication.shared.open(url)
            }
        }
    }
}

/// Lays a reply out block by block, because SwiftUI's Text ignores Markdown
/// lists, headings and paragraph breaks.
struct MarkdownText: View {
    let text: String

    init(_ text: String) { self.text = text }

    private enum Block {
        case heading(Int, String)
        case item(marker: String, depth: Int, text: String)
        case quote(String)
        case code(String)
        case table([[String]])
        case rule
        case paragraph(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case let .heading(level, value):
            inline(value)
                .font(AppFont.font(level == 1 ? 23 : level == 2 ? 20 : 18, .semibold))
                .padding(.top, 6)
        case let .item(marker, depth, value):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(marker).frame(minWidth: 18, alignment: .trailing)
                inline(value)
            }
            .padding(.leading, CGFloat(depth) * 20)
        case let .quote(value):
            inline(value)
                .opacity(0.8)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().frame(width: 3).opacity(0.4) }
        case let .code(value):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(value)
                    .font(.system(size: 14, design: .monospaced))
                    .fixedSize()
                    .padding(12)
            }
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        case let .table(rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                inline(cell)
                                    .fontWeight(index == 0 ? .semibold : .regular)
                                    .frame(maxWidth: 220, alignment: .leading)
                            }
                        }
                        if index == 0 { Divider() }
                    }
                }
            }
        case .rule:
            Divider()
        case let .paragraph(value):
            inline(value).lineSpacing(4)
        }
    }

    /// Bold, italic, inline code and links.
    private func inline(_ value: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: value, options: options) else { return Text(value) }
        return Text(attributed)
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var code: [String]?
        var table: [[String]] = []

        func flushTable() {
            if !table.isEmpty { result.append(.table(table)); table = [] }
        }

        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushTable()
                if let open = code {
                    result.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    code = []
                }
                continue
            }
            if code != nil { code?.append(line); continue }

            if trimmed.hasPrefix("|") {
                let cells = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                // Skip the |---|---| separator row.
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            flushTable()

            let depth = min(line.prefix { $0 == " " || $0 == "\t" }.count / 2, 3)

            if trimmed.isEmpty { continue }
            if trimmed == "---" || trimmed == "***" {
                result.append(.rule)
            } else if let mark = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                result.append(.heading(trimmed.prefix { $0 == "#" }.count, String(trimmed[mark.upperBound...])))
            } else if let mark = trimmed.range(of: #"^[-*+•◦]\s+"#, options: .regularExpression) {
                result.append(.item(marker: "•", depth: depth, text: String(trimmed[mark.upperBound...])))
            } else if let mark = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                let number = trimmed[mark].trimmingCharacters(in: .whitespaces)
                result.append(.item(marker: number, depth: depth, text: String(trimmed[mark.upperBound...])))
            } else if trimmed.hasPrefix(">") {
                result.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else {
                result.append(.paragraph(trimmed))
            }
        }

        flushTable()
        // A code block that is still streaming in.
        if let open = code { result.append(.code(open.joined(separator: "\n"))) }
        return result
    }
}

struct SettingsView: View {
    var body: some View {
        Form {
            Section("Model") {
                LabeledContent("Model", value: "DeepSeek Flash")
            }
        }
        .presentationDetents([.medium])
    }
}
