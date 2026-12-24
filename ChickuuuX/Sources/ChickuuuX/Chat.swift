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

// The user's 👍 / 👎 on an assistant answer.
enum FeedbackVote: String {
    case like
    case dislike
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var failed = false
    var images: [WebImage] = []
    var vote: FeedbackVote?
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

    /// Records 👍 / 👎 on an answer so future replies learn the user's taste.
    func vote(_ vote: FeedbackVote, on id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        let message = messages[index]
        guard message.isUser == false, !message.failed else { return }
        // Tapping the same vote again clears it.
        if message.vote == vote {
            withAnimation { messages[index].vote = nil }
            return
        }
        let previous = message.vote
        let question = messages[..<index].last(where: { $0.isUser })?.text ?? ""
        withAnimation { messages[index].vote = vote }
        Task {
            do {
                try await sendFeedback(vote: vote, question: question, answer: message.text)
            } catch {
                // Roll back the visible vote if it could not be saved.
                if let current = messages.firstIndex(where: { $0.id == id }), messages[current].vote == vote {
                    withAnimation { messages[current].vote = previous }
                }
            }
        }
    }

    private func sendFeedback(vote: FeedbackVote, question: String, answer: String) async throws {
        guard let url = URL(string: AppConfig.server + "/api/feedback") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(AppConfig.appSecret, forHTTPHeaderField: "x-app-secret")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "vote": vote.rawValue,
            "question": question,
            "answer": answer,
        ])
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw URLError(.badServerResponse) }
    }

    private func update(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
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
            }
        }
        try Task.checkCancellation()
        if !pending.isEmpty { show(pending[...]) }
    }
}

struct ChatView: View {
    @ObservedObject var chat: ChatStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 24) {
                    ForEach(chat.messages) { message in
                        row(message)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .modifier(JumpToLatest { withAnimation(.snappy) { proxy.scrollTo(chat.messages.last?.id, anchor: .bottom) } })
            // Scroll only when a question is sent. Arriving text never moves the view.
            .onChange(of: chat.messages.count) {
                guard let question = chat.messages.last(where: { $0.isUser }) else { return }
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(question.id, anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private func row(_ message: ChatMessage) -> some View {
        if message.isUser {
            Text(message.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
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
                if !message.failed && !message.text.isEmpty {
                    actionRow(message)
                }
                if !message.failed {
                    Text("ChickuuuX is AI and can make mistakes.")
                        .font(AppFont.font(12))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Copy / 👍 / 👎 under an assistant answer.
    private func actionRow(_ message: ChatMessage) -> some View {
        HStack(spacing: 2) {
            Button {
                UIPasteboard.general.string = message.text
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Copy")

            Button {
                chat.vote(.like, on: message.id)
            } label: {
                Image(systemName: message.vote == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Like")

            Button {
                chat.vote(.dislike, on: message.id)
            } label: {
                Image(systemName: message.vote == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dislike")

            ShareLink(item: message.text) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Share")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.78))
        .symbolRenderingMode(.monochrome)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, -8)
        .padding(.top, 2)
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
        case steps([Step])
        case quote(String)
        case code(String)
        case flow(FlowData)
        case compare(CompareData)
        case table([[String]])
        case rule
        case paragraph(String)
    }

    struct Step: Identifiable {
        let id = UUID()
        let marker: String
        let title: String?
        let body: String
        let subItems: [String]
    }

    private func isIntro(_ block: Block) -> Bool {
        if case let .paragraph(value) = block {
            return value.count <= 70 && !value.hasSuffix(".")
        }
        return false
    }

    var body: some View {
        let items = blocks
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, block in
                view(for: block)
                    .padding(.top, topSpacing(before: index, in: items))
                    .transition(.opacity)
            }
        }
        .font(AppFont.font(17))
        .lineSpacing(5)
    }

    /// Tighter spacing so a list/steps block sits snugly between the paragraph
    /// above and the paragraph below, while standalone blocks keep their air.
    private func topSpacing(before index: Int, in items: [Block]) -> CGFloat {
        guard index > 0 else { return 0 }
        if case .heading = items[index] { return 26 }
        if case .rule = items[index] { return 22 }
        if case .rule = items[index - 1] { return 4 }
        if case .item = items[index - 1], case .item = items[index] { return 8 }
        switch (items[index - 1], items[index]) {
        case (.paragraph, .steps), (.paragraph, .item),
             (.steps, .paragraph), (.item, .paragraph),
             (.steps, .item), (.item, .steps):
            return 8
        default:
            return isIntro(items[index - 1]) || isIntro(items[index]) ? 8 : 14
        }
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case let .heading(level, value):
            inline(value)
                .font(AppFont.font(level == 1 ? 25 : level == 2 ? 22 : 19, .semibold))
        case let .item(marker, depth, value):
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if marker == "•" {
                    Circle()
                        .frame(width: 6, height: 6)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                } else {
                    Text(marker)
                }
                inline(value)
            }
            .padding(.leading, 8 + CGFloat(depth) * 20)
        case let .steps(items):
            StepsCard(steps: items)
        case let .quote(value):
            inline(value)
                .opacity(0.8)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().frame(width: 3).opacity(0.4) }
        case let .code(value):
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    UIPasteboard.general.string = value
                } label: {
                    Label("Copy code", systemImage: "doc.on.doc")
                        .font(AppFont.font(13))
                        .opacity(0.7)
                        .padding(12)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .trailing)

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(value)
                        .font(.system(size: 14, design: .monospaced))
                        .fixedSize()
                        .padding([.horizontal, .bottom], 14)
                }
            }
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        case let .table(rows):
            // Narrow tables fill the width; wide ones scroll sideways.
            if (rows.first?.count ?? 0) <= 3 {
                table(rows, cellWidth: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    table(rows, cellWidth: 160).fixedSize(horizontal: true, vertical: false)
                }
            }
        case let .flow(data):
            FlowCard(data: data)
        case let .compare(data):
            CompareCard(data: data)
        case .rule:
            Divider().overlay(.white.opacity(0.1))
        case let .paragraph(value):
            inline(value)
        }
    }

    /// Ruled rows with no outer border.
    private func table(_ rows: [[String]], cellWidth: CGFloat) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                GridRow {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        inline(cell)
                            .font(AppFont.font(15, index == 0 ? .semibold : .regular))
                            .frame(maxWidth: cellWidth, alignment: .leading)
                    }
                }
                Divider()
                    .overlay(.white.opacity(0.12))
                    .gridCellUnsizedAxes(.horizontal)
            }
        }
    }

    /// Bold, italic, inline code and links.
    private func inline(_ value: String) -> Text {
        inlineValue(value)
    }

    private func inlineValue(_ value: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: value, options: options) else { return Text(value) }
        return Text(attributed)
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var code: [String]?
        var language = ""

        // A finished fenced block: a card if it is valid card JSON, else code.
        func fenced(_ lines: [String]) -> Block {
            let body = lines.joined(separator: "\n")
            let json = Data(body.utf8)
            if language == "flow", let data = try? JSONDecoder().decode(FlowData.self, from: json) {
                return .flow(data)
            }
            if language == "compare", let data = try? JSONDecoder().decode(CompareData.self, from: json) {
                return .compare(data)
            }
            return .code(body)
        }
        var table: [[String]] = []
        var steps: [Step] = []

        func flushTable() {
            if !table.isEmpty { result.append(.table(table)); table = [] }
        }
        func flushSteps() {
            if !steps.isEmpty { result.append(.steps(steps)); steps = [] }
        }

        // Turn "**Title** body" / "**Title**: body" / "**Title** – body"
        // into separate title/body parts.
        func splitTitle(_ value: String) -> (String?, String) {
            let pattern = #"^\*\*([^*]+)\*\*"#
            guard let range = value.range(of: pattern, options: .regularExpression) else {
                return (nil, value)
            }
            let title = String(value[range]).replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            var rest = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
            // Drop a leading ":", "–", "—" or "-" separator.
            for sep in [":", "–", "—", " -"] where rest.hasPrefix(sep) {
                rest = String(rest.dropFirst(sep.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            return (title, rest)
        }

        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            let depth = min(indent / 2, 3)

            if trimmed.hasPrefix("```") {
                flushTable(); flushSteps()
                if let open = code {
                    result.append(fenced(open))
                    code = nil
                } else {
                    code = []
                    language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                }
                continue
            }
            if code != nil { code?.append(line); continue }

            if trimmed.hasPrefix("|") {
                flushSteps()
                let cells = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                // Skip the |---|---| separator row.
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            flushTable()

            if trimmed.isEmpty {
                // Blank lines inside a steps group are ignored; the group is
                // flushed when a non-step line arrives.
                continue
            }

            if let mark = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                let number = trimmed[mark].trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[mark.upperBound...])
                let (title, body) = splitTitle(value)
                steps.append(Step(marker: number, title: title, body: body, subItems: []))
            } else if trimmed.isEmpty {
                continue
            } else if !steps.isEmpty {
                // Inside a numbered step: indented bullets belong to it.
                if let mark = trimmed.range(of: #"^[-*+•◦]\s+"#, options: .regularExpression) {
                    let sub = String(trimmed[mark.upperBound...])
                    let last = steps[steps.count - 1]
                    steps[steps.count - 1] = Step(
                        marker: last.marker,
                        title: last.title,
                        body: last.body,
                        subItems: last.subItems + [sub]
                    )
                } else if trimmed == "---" || trimmed == "***" {
                    flushSteps(); result.append(.rule)
                } else {
                    // Continuation line of the step's body.
                    let last = steps[steps.count - 1]
                    let prefix = last.body.isEmpty || last.title == nil ? "" : " "
                    steps[steps.count - 1] = Step(
                        marker: last.marker,
                        title: last.title,
                        body: last.body + prefix + trimmed,
                        subItems: last.subItems
                    )
                }
            } else if trimmed == "---" || trimmed == "***" {
                result.append(.rule)
            } else if let mark = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                result.append(.heading(trimmed.prefix { $0 == "#" }.count, String(trimmed[mark.upperBound...])))
            } else if let mark = trimmed.range(of: #"^[-*+•◦]\s+"#, options: .regularExpression) {
                result.append(.item(marker: "•", depth: depth, text: String(trimmed[mark.upperBound...])))
            } else if trimmed.hasPrefix(">") {
                result.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else {
                result.append(.paragraph(trimmed))
            }
        }

        flushSteps()
        flushTable()
        // A code block that is still streaming in.
        // Half-received card JSON stays hidden until its block closes.
        if let open = code, language != "flow", language != "compare" {
            result.append(.code(open.joined(separator: "\n")))
        }
        return result
    }
}

/// A round "down" button, shown while there is more of the chat below.
private struct JumpToLatest: ViewModifier {
    let action: () -> Void
    @State private var hasMore = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { area in
                    area.contentSize.height + area.contentInsets.bottom - area.visibleRect.maxY > 60
                } action: { _, more in
                    withAnimation(.easeOut(duration: 0.2)) { hasMore = more }
                }
                .overlay(alignment: .bottom) {
                    if hasMore {
                        Button(action: action) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 8)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Scroll to latest")
                    }
                }
        } else {
            content
        }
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
