import SwiftUI

/// The same selected caption stays in the answer pane across rotations.
struct QuoteCard: View {
    @ObservedObject var live: LiveConversation
    let analysis: QuoteAnalysis
    let translation: String?
    let compact: Bool
    let wide: Bool
    let dismissKeyboard: () -> Void

    private var header: some View {
        HStack(spacing: 2) {
            Button {
                if compact {
                    dismissKeyboard()
                    live.quoteExpanded = true
                } else {
                    live.quoteExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    if compact {
                        Text(verbatim: analysis.preview).lineLimit(2).foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    } else {
                        Image(systemName: "quote.opening").accessibilityHidden(true)
                        Text("引用原句").bold()
                    }
                    Spacer(minLength: 0)
                    if !compact {
                        if analysis.selected.count < analysis.targets.count {
                            Text("\(analysis.selected.count)/\(analysis.targets.count)").font(.caption)
                        }
                        Text(live.quoteExpanded ? "收起" : "展开")
                    }
                    Image(systemName: !compact && live.quoteExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold())
                }
                .font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityHint(compact ? "收起键盘并展开原句" : "查看或收起完整的双语原句")
            .accessibilityIdentifier("quote.disclosure")
            Divider().frame(height: 16).padding(.leading, 6)
            Button {
                dismissKeyboard()
                live.closeQuestion()
            } label: {
                Image(systemName: "xmark").foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("取消引用并恢复草稿")
        }.foregroundStyle(accent).padding(.leading, 15)
    }

    private func bilingual(_ japanese: String, _ chinese: String?, color: Color, bold: Bool) -> some View {
        VStack(alignment: .leading, spacing: wide ? 1 : 2) {
            Text(verbatim: japanese).font(.subheadline.weight(bold ? .semibold : .regular))
                .foregroundStyle(color)
            if let chinese {
                Text(verbatim: chinese).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func line(_ index: Int, translation: String?) -> some View {
        let target = analysis.targets.contains(index)
        let checked = analysis.selected.contains(index)
        if target {
            let locked = checked && analysis.selected.count == 1
            Button {
                live.toggleTarget(index)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(checked ? accent : Color.secondary)
                        .frame(width: 20).accessibilityHidden(true)
                    bilingual(analysis.sentences[index], translation, color: checked ? accent : .primary, bold: true)
                }
                .padding(.horizontal, 8).padding(.vertical, wide ? 2 : 5).frame(minHeight: 44)
                .background(checked ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .accessibilityValue(checked ? "已选" : "未选")
            .accessibilityHint(locked ? "至少保留一个回答目标" : "切换是否回答这一句")
            .disabled(locked || !live.enabled || live.working)
        } else {
            bilingual(analysis.sentences[index], translation,
                      color: analysis.targets.isEmpty ? .primary : .secondary, bold: false)
                .padding(.leading, analysis.targets.isEmpty ? 8 : 36).padding(.vertical, wide ? 0 : 3)
        }
    }

    private var details: some View {
        let lines = translation.flatMap { analysis.alignedTranslation($0) }
        return VStack(alignment: .leading, spacing: wide ? 1 : 3) {
            if live.quoteExpanded {
                ForEach(analysis.sentences.indices, id: \.self) { index in
                    line(index, translation: lines?[index])
                }
                if lines == nil, let translation {
                    Text("整段译文").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(verbatim: translation).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let preview = lines.map { translated in
                    QuoteAnalysis.paragraph(analysis.previewIndices.map { translated[$0] })
                }
                bilingual(analysis.preview, preview ?? (analysis.targets.isEmpty ? translation : nil),
                          color: .primary, bold: true).padding(.horizontal, 8)
            }
        }.padding(.horizontal, 8).padding(.bottom, wide ? 6 : 9)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !compact { details }
        }
        .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .leading) {
            Capsule().fill(accent).frame(width: 3).padding(.leading, 4).padding(.vertical, 8)
        }
    }
}
