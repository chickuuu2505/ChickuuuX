import SwiftUI

/// Cards the model asks for with a ```flow or ```compare block holding JSON.
struct FlowData: Decodable {
    struct Step: Decodable {
        let title: String
        var subtitle: String?
        var icon: String?
        var highlight: Bool?
    }
    let steps: [Step]
}

struct CompareData: Decodable {
    struct Item: Decodable {
        let title: String
        var badge: String?
        var value: String?
        var text: String?
        var positive: Bool?
    }
    let items: [Item]
}

private struct CardFrame: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
    }
}

struct FlowCard: View {
    let data: FlowData

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(data.steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Image(systemName: "arrow.down").font(.system(size: 15)).opacity(0.6)
                }
                VStack(spacing: 6) {
                    // Unknown symbol names are skipped.
                    if let icon = step.icon, UIImage(systemName: icon) != nil {
                        Image(systemName: icon).font(.system(size: 22)).padding(.bottom, 4)
                    }
                    Text(step.title).font(AppFont.font(17, .semibold))
                    if let subtitle = step.subtitle {
                        Text(subtitle).font(AppFont.font(14)).opacity(0.6)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(
                    (step.highlight == true ? Color.green : Color.blue).opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 14)
                )
            }
        }
        .modifier(CardFrame())
    }
}

struct CompareCard: View {
    let data: CompareData

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(data.items.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Divider().overlay(.white.opacity(0.1))
                }
                HStack(alignment: .top) {
                    Text(item.title).font(AppFont.font(17, .semibold))
                    Spacer()
                    if let badge = item.badge {
                        Text(badge)
                            .font(AppFont.font(12, .medium))
                            .foregroundStyle(item.positive == true ? Color.green : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((item.positive == true ? Color.green : .white).opacity(0.14), in: Capsule())
                    }
                }
                if let value = item.value {
                    Text(value)
                        .font(AppFont.font(26, .semibold))
                        .foregroundStyle(item.positive == true ? Color.green : .white)
                }
                if let text = item.text {
                    Text(text).font(AppFont.font(16))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardFrame())
    }
}
