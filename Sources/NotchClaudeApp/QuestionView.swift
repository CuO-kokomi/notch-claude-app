import SwiftUI

// 提问模式：Claude 调 AskUserQuestion 时，展开的面板整块变成题目 + 选项卡片。
// 逐题作答，最后一题答完一次性把 answers 回传；随时可以「去终端回答」交还给终端。
struct QuestionView: View {
    let request: QuestionRequest
    let projectName: String?
    let onAnswer: ([String: String]) -> Void
    let onDeferToTerminal: () -> Void

    @State private var index = 0
    @State private var answers: [String: String] = [:]
    @State private var multiSelection: Set<String> = []
    @State private var hoveredLabel: String?

    private var question: ChoiceQuestion { request.questions[index] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Text(question.question)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            options
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: hoveredLabel)
        .animation(.easeOut(duration: 0.12), value: multiSelection)
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "questionmark.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.pink)
            Text("Claude 在问")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            if let header = question.header, !header.isEmpty {
                Text(header)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.pink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.pink.opacity(0.18)))
            }
            Text(subtitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 6)
            if question.multiSelect {
                Button(action: confirmMultiSelection) {
                    Text(multiSelection.isEmpty ? "至少选一项" : "确定 · \(multiSelection.count)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.pink.opacity(multiSelection.isEmpty ? 0.35 : 0.9)))
                }
                .buttonStyle(.plain)
                .disabled(multiSelection.isEmpty)
            }
            // 想补充说明或选「其它」：交还终端，并把那个终端切到前台。
            Button(action: onDeferToTerminal) {
                HStack(spacing: 3) {
                    Text("去终端回答")
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(hoveredLabel == "__terminal" ? 0.9 : 0.6))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(hoveredLabel == "__terminal" ? 0.16 : 0.08)))
            }
            .buttonStyle(.plain)
            .onHover { hoveredLabel = $0 ? "__terminal" : nil }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let projectName { parts.append(projectName) }
        if request.questions.count > 1 { parts.append("\(index + 1)/\(request.questions.count)") }
        if question.multiSelect { parts.append("可多选") }
        return parts.joined(separator: " · ")
    }

    // MARK: - 选项

    // 2–3 个选项排一行（描述给两行）；4 个排成 2×2（描述一行），保证塞进固定高度的面板。
    @ViewBuilder
    private var options: some View {
        let opts = question.options
        if opts.count <= 3 {
            HStack(spacing: 8) {
                ForEach(opts, id: \.label) { optionCard($0, descriptionLines: 2) }
            }
        } else {
            let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(opts, id: \.label) { optionCard($0, descriptionLines: 1) }
            }
        }
    }

    private func optionCard(_ option: ChoiceQuestion.Option, descriptionLines: Int) -> some View {
        let selected = multiSelection.contains(option.label)
        let hovered = hoveredLabel == option.label
        return Button(action: { choose(option) }) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if question.multiSelect {
                        Image(systemName: selected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? .pink : .white.opacity(0.5))
                    }
                    Text(option.label)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if let description = option.description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(descriptionLines)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.pink.opacity(0.22) : .white.opacity(hovered ? 0.15 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? Color.pink.opacity(0.7) : .white.opacity(hovered ? 0.18 : 0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(option.description ?? option.label)
        .onHover { hoveredLabel = $0 ? option.label : nil }
    }

    // MARK: - 作答

    private func choose(_ option: ChoiceQuestion.Option) {
        if question.multiSelect {
            if multiSelection.contains(option.label) {
                multiSelection.remove(option.label)
            } else {
                multiSelection.insert(option.label)
            }
            return
        }
        record(option.label)
    }

    private func confirmMultiSelection() {
        // 按选项原顺序拼接，和终端多选的输出一致。
        let labels = question.options.map(\.label).filter { multiSelection.contains($0) }
        guard !labels.isEmpty else { return }
        record(labels.joined(separator: ", "))
    }

    private func record(_ answer: String) {
        answers[question.question] = answer
        if index + 1 < request.questions.count {
            multiSelection = []
            hoveredLabel = nil
            withAnimation(.easeOut(duration: 0.15)) { index += 1 }
        } else {
            onAnswer(answers)
        }
    }
}
