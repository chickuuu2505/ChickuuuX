import SwiftUI

/// Numbered steps rendered as a clean card with a spine connecting the step
/// numbers — like a modern AI answer. Each step can have a bold title, a body
/// and nested bullet points.
struct StepsCard: View {
    let steps: [MarkdownText.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                stepRow(step, isFirst: index == 0, isLast: index == steps.count - 1)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func stepRow(_ step: MarkdownText.Step, isFirst: Bool, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Number column with the connecting spine.
            VStack(spacing: 0) {
                Text(step.marker)
                    .font(AppFont.font(15, .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 22, alignment: .trailing)
                    .padding(.top, 1)
                if !isLast {
                    Rectangle()
                        .fill(.white.opacity(0.14))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 6)
                }
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 6) {
                if let title = step.title {
                    inline(title)
                        .font(AppFont.font(17, .semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !step.body.isEmpty {
                    inline(step.body)
                        .font(AppFont.font(16))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !step.subItems.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(step.subItems.enumerated()), id: \.offset) { _, sub in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle()
                                    .fill(.white.opacity(0.75))
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 7)
                                inline(sub)
                                    .font(AppFont.font(16))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.bottom, isLast ? 10 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.top, isFirst ? 6 : 0)
    }

    private func inline(_ value: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: value, options: options) else { return Text(value) }
        return Text(attributed)
    }
}
