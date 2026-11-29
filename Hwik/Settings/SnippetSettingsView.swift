import AppKit
import SwiftUI

/// 스니펫 탭: 왼쪽 목록 + 오른쪽 편집(이름·키워드·내용, 자리표시 넣기, 붙여넣을 모양 미리보기). 고치는 즉시 저장.
struct SnippetSettingsView: View {
    @ObservedObject var store: SnippetStore
    @ObservedObject var model: SettingsModel
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $model.snippetSelection) {
                    ForEach(store.snippets) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name.isEmpty ? L("snippet.no_name") : s.name).lineLimit(1)
                            if !s.trimmedKeyword.isEmpty {
                                Text(s.trimmedKeyword)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(s.id)
                    }
                }
                .listStyle(.inset)
                .overlay {
                    if store.snippets.isEmpty {
                        Text(L("snippet.list_empty"))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                }
                Divider()
                HStack(spacing: 2) {
                    Button { addSnippet() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help(L("snippet.new"))
                    Button { confirmDelete = true } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .disabled(model.snippetSelection == nil)
                        .help(L("common.delete"))
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 200)

            Divider()

            if let id = model.snippetSelection, store.snippet(id: id) != nil {
                SnippetEditor(store: store, id: id)
                    .id(id)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text(L("snippet.pick_or_new")).foregroundStyle(.secondary)
                    Text(L("snippet.how_used"))
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 700, height: 470)
        .onAppear {
            if model.snippetSelection == nil { model.snippetSelection = store.snippets.first?.id }
        }
        .alert(L("snippet.delete_confirm", ["name": selectedName]), isPresented: $confirmDelete) {
            Button(L("common.delete"), role: .destructive) { deleteSelected() }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    private var selectedName: String {
        model.snippetSelection.flatMap { store.snippet(id: $0)?.name } ?? ""
    }

    private func addSnippet() {
        let s = store.add(Snippet(name: L("snippet.new"), text: ""))
        model.snippetSelection = s.id
    }

    private func deleteSelected() {
        guard let id = model.snippetSelection, let i = store.snippets.firstIndex(where: { $0.id == id }) else { return }
        store.delete(id: id)
        let rest = store.snippets
        model.snippetSelection = rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
    }
}

private struct SnippetEditor: View {
    @ObservedObject var store: SnippetStore
    let id: UUID
    @StateObject private var textHandle = TextViewHandle()

    private var snippet: Binding<Snippet> {
        Binding(get: { store.snippet(id: id) ?? Snippet(id: id, name: "", text: "") },
                set: { store.update($0) })
    }

    var body: some View {
        let s = snippet.wrappedValue
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text(L("snippet.field.name")).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    TextField(L("snippet.field.name_placeholder"), text: snippet.name)
                }
                GridRow {
                    Text(L("snippet.field.keyword")).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField(L("snippet.field.keyword_placeholder"), text: snippet.keyword)
                            .font(.system(.body, design: .monospaced))
                        if let clash = store.keywordClash(for: s) {
                            Label(L("snippet.keyword_clash", ["name": clash.name]), systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("snippet.field.text")).foregroundStyle(.secondary)
                    Spacer()
                    ForEach(["{date}", "{time}", "{clipboard}", "{cursor}"], id: \.self) { token in
                        Button(token) { textHandle.insert(token) }
                            .font(.system(size: 11, design: .monospaced))
                            .controlSize(.small)
                    }
                    Menu {
                        ForEach(Self.moreTokens, id: \.0) { t in
                            Button("\(t.0)  — \(t.1)") { textHandle.insert(t.0) }
                        }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help(L("snippet.more_tokens"))
                }
                SnippetTextView(text: snippet.text, handle: textHandle)
                    .frame(minHeight: 150)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("snippet.preview")).font(.caption).foregroundStyle(.secondary)
                Text(Self.previewText(s.text))
                    .font(.system(size: 12))
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    static var moreTokens: [(String, String)] {
        [
            ("{datetime}", L("snippet.token.datetime")), ("{weekday}", L("snippet.token.weekday")),
            ("{date:yyyy.MM.dd}", L("snippet.token.date_format")), ("{time:HH:mm:ss}", L("snippet.token.time_format")),
            ("{uuid}", L("snippet.token.uuid")),
        ]
    }

    /// 지금 시각·클립보드로 채운 모양, 커서 자리는 ▏
    static func previewText(_ template: String) -> String {
        guard !template.isEmpty else { return "—" }
        let exp = SnippetExpander.expand(template, clipboard: NSPasteboard.general.string(forType: .string))
        guard let back = exp.cursorBack else { return exp.text }
        var t = exp.text
        t.insert("▏", at: t.index(t.endIndex, offsetBy: -back))
        return t
    }
}

/// 자리표시 버튼이 커서 자리에 끼워 넣을 수 있게 NSTextView를 잡아 둔다
final class TextViewHandle: ObservableObject {
    weak var textView: NSTextView?

    func insert(_ s: String) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        tv.insertText(s, replacementRange: tv.selectedRange())
    }
}

/// 여러 줄 편집기. 코드 조각이 망가지지 않게 똑똑한 따옴표·대시·자동 고침을 끈다.
private struct SnippetTextView: NSViewRepresentable {
    @Binding var text: String
    let handle: TextViewHandle

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.drawsBackground = false
        scroll.drawsBackground = false
        tv.string = text
        handle.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if tv.string != text { tv.string = text }
        handle.textView = tv
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SnippetTextView
        init(_ p: SnippetTextView) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}
