import SwiftUI

// MARK: 일반

/// 아래 띠 바로가기 하나 켜고 끄기: "스니펫  ⇧⌘S"(단축키가 없으면 키 표시 없이)
private struct FooterItemToggle: View {
    let item: FooterItem
    let key: String?
    @AppStorage private var shown: Bool

    init(item: FooterItem, key: String?) {
        self.item = item
        self.key = key
        _shown = AppStorage(wrappedValue: item.shownByDefault, item.defaultsKey)
    }

    var body: some View {
        // 기능 스위치(잠자기 방지 등)와 헷갈리지 않게 체크 상자로
        Toggle(isOn: $shown) {
            HStack(spacing: 8) {
                Text(item.title)
                if let key { Text(key).font(.callout.monospaced()).foregroundStyle(.secondary) }
            }
        }
        .toggleStyle(.checkbox)
        // 클립보드 단축키를 끄면 아래에 보일 것이 없다
        .disabled(item == .clipboard && key == nil)
    }
}

struct GeneralSettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var keepAwake = KeepAwake.shared
    @AppStorage(SearchEngine.SuggestionPrefs.shownKey) private var suggestionsShown = true
    @AppStorage(SearchEngine.SuggestionPrefs.countKey) private var suggestionsCount = SearchEngine.SuggestionPrefs.defaultCount

    var body: some View {
        Form {
            languageSection

            Section {
                Toggle(L("settings.login"), isOn: Binding(get: { model.loginItem }, set: { model.actions?.setLoginItem($0) }))
                    .disabled(!model.loginItemAvailable)
                if !model.loginItemAvailable {
                    Text(L("settings.login.unavailable")).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section(L("settings.section.hotkeys")) {
                LabeledContent(L("settings.hotkey.launcher")) {
                    HotKeyRecorder(spec: model.launcherHotKey, onRecording: recording) { model.actions?.setHotKey($0, for: .launcher) }
                }
            }

            Section {
                Toggle(L("settings.suggestions.show"), isOn: $suggestionsShown)
                Picker(L("settings.suggestions.count"), selection: $suggestionsCount) {
                    ForEach(Array(SearchEngine.SuggestionPrefs.countRange), id: \.self) {
                        Text(L("settings.suggestions.count_value", ["n": $0])).tag($0)
                    }
                }
                .disabled(!suggestionsShown)
            } header: {
                Text(L("settings.section.search"))
            } footer: {
                Text(L("settings.suggestions.footer")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(isOn: Binding(get: { keepAwake.isOn }, set: { if $0 { keepAwake.start(source: .settings) } else { keepAwake.stop(source: .settings) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("command.keepawake"))
                        if keepAwake.isOn {
                            Text(keepAwake.untilText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle(L("keepawake.display"), isOn: $keepAwake.keepsDisplayOn)
            } footer: {
                Text(L(keepAwake.keepsDisplayOn ? "keepawake.footer_display" : "keepawake.footer")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(FooterItem.allCases, id: \.self) { item in
                    FooterItemToggle(item: item, key: item == .clipboard ? model.clipboardHotKey?.display : item.fixedKey)
                }
            } header: {
                Text(L("settings.footer.header"))
            } footer: {
                Text(L("settings.footer.note")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // 높이를 정해 두면 Form이 넘칠 때 스스로 스크롤한다(내용 높이에 맞추면 작은 화면에서 잘림)
        .frame(width: 560, height: 640)
    }

    private func recording(_ on: Bool) { model.actions?.setHotKeyRecording(on) }

    private var languageSection: some View {
        Section {
            Picker(L("settings.language"), selection: Binding(get: {
                // 고른 언어팩 파일이 지워졌으면 실제로 쓰는 시스템 언어로 보인다
                l10n.packs.contains { $0.code == l10n.preference } ? l10n.preference : L10n.systemPreference
            }, set: { l10n.setPreference($0) })) {
                Text(L("settings.language.system", ["name": l10n.packs.first { $0.code == l10n.resolve(L10n.systemPreference) }?.name ?? "English"]))
                    .tag(L10n.systemPreference)
                Divider()
                ForEach(l10n.packs) { p in
                    Text(p.coverage < 0.995 ? L("settings.language.coverage", ["name": p.name, "percent": Int((p.coverage * 100).rounded(.down))]) : p.name)
                        .tag(p.code)
                }
            }
            LabeledContent(L("settings.language.packs")) {
                HStack(spacing: 8) {
                    Button(L("settings.language.reload")) { l10n.reloadUserPacks() }
                    Button(L("settings.language.open_folder")) {
                        _ = try? l10n.writeTemplate()
                        NSWorkspace.shared.open(l10n.userDir)
                    }
                }
            }
            if !l10n.problems.isEmpty {
                Label(L("settings.language.unreadable", ["files": l10n.problems.joined(separator: ", ")]), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        } footer: {
            Text(L("settings.language.footer")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: 클립보드

struct ClipboardSettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L("settings.clip.hotkey")) {
                    HotKeyRecorder(spec: model.clipboardHotKey, allowClear: true, onRecording: { model.actions?.setHotKeyRecording($0) }) {
                        model.actions?.setHotKey($0, for: .clipboard)
                    }
                }
            }

            Section {
                Toggle(L("settings.clip.record"), isOn: Binding(get: { !model.clipboardPaused },
                                                     set: { model.actions?.setClipboardPaused(!$0) }))
                Picker(L("settings.clip.max_count"), selection: Binding(get: { model.clipMaxCount }, set: {
                    model.actions?.setClipLimits(maxCount: $0, maxAgeDays: model.clipMaxAgeDays)
                })) {
                    ForEach(SettingsModel.clipCountChoices, id: \.self) { Text(L("settings.clip.count_choice", ["n": $0.formatted()])).tag($0) }
                }
                Picker(L("settings.clip.max_age"), selection: Binding(get: { model.clipMaxAgeDays }, set: {
                    model.actions?.setClipLimits(maxCount: model.clipMaxCount, maxAgeDays: $0)
                })) {
                    ForEach(SettingsModel.clipDayChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                LabeledContent(L("settings.clip.now")) {
                    HStack(spacing: 10) {
                        Text(model.clipPinned > 0 ? L("settings.clip.count_pinned", ["n": model.clipCount, "pinned": model.clipPinned])
                                                 : L("settings.clip.count", ["n": model.clipCount]))
                            .foregroundStyle(.secondary)
                        Button(L("settings.clip.clear")) { confirmClear = true }
                            .disabled(model.clipCount - model.clipPinned <= 0)
                    }
                }
            } header: {
                Text(L("settings.clip.header"))
            } footer: {
                Text(L("settings.clip.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 380)
        .alert(L("clip.clear.title", ["n": model.clipCount - model.clipPinned]), isPresented: $confirmClear) {
            Button(L("clip.clear.button"), role: .destructive) { model.actions?.clearClipboardHistory() }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            Text(model.clipPinned > 0 ? L("clip.clear.keeps_pinned", ["n": model.clipPinned]) : L("clip.clear.irreversible"))
        }
    }
}

// MARK: 창 관리

struct WindowSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(L("settings.window.enable"), isOn: Binding(get: { model.windowHotKeysEnabled },
                                                  set: { model.actions?.setWindowHotKeysEnabled($0) }))
                if let note = model.windowNote {
                    Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
            } footer: {
                Text(L("settings.window.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("settings.section.hotkeys")) {
                ForEach(WindowAction.allCases, id: \.self) { a in
                    LabeledContent {
                        HotKeyRecorder(spec: model.windowHotKeys[a], allowClear: true,
                                       onRecording: { model.actions?.setHotKeyRecording($0) }) {
                            model.actions?.setHotKey($0, for: .window(a))
                        }
                        .disabled(!model.windowHotKeysEnabled)
                    } label: {
                        Label {
                            Text(a.title)
                        } icon: {
                            Image(systemName: a.symbol).foregroundStyle(.purple)
                        }
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button(L("settings.window.reset")) { model.actions?.resetWindowHotKeys() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 640)
    }
}

// MARK: 스크립트

struct ScriptSettingsView: View {
    @ObservedObject var model: SettingsModel

    private static var sample: String {
        """
        #!/bin/bash
        # @hwik.title    \(L("settings.scripts.sample_title"))
        # @hwik.keyword  wiki
        # @hwik.mode     silent      # silent | copy | paste | list
        # @hwik.argument required    # none | optional | required
        # @hwik.icon     book        # \(L("settings.scripts.sample_icon"))
        open "https://wiki.example.com/search?q=$1"
        """
    }

    var body: some View {
        Form {
            Section(L("settings.scripts.folder")) {
                LabeledContent {
                    Button(L("common.open_in_finder")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: model.scriptsDir, isDirectory: true))
                    }
                } label: {
                    Text(model.scriptsDir.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
            }

            Section(L("settings.scripts.loaded", ["n": model.scripts.count])) {
                if model.scripts.isEmpty {
                    Text(L("settings.scripts.empty"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.scripts, id: \.url) { s in
                    HStack(spacing: 10) {
                        Image(systemName: s.symbol)
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.green.gradient))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title)
                            Text(Self.describe(s)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let k = s.keyword {
                            Text(k)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                    }
                }
            }

            Section {
                Text(Self.sample)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } header: {
                Text(L("settings.scripts.howto"))
            } footer: {
                Text(L("settings.scripts.footer"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 520)
    }

    static func describe(_ s: ScriptCommand) -> String {
        let mode: String
        switch s.mode {
        case .silent: mode = L("script.mode.silent")
        case .copy: mode = L("script.mode.copy")
        case .paste: mode = L("script.mode.paste")
        case .list: mode = L("script.mode.list")
        }
        let arg: String
        switch s.argument {
        case .none: arg = ""
        case .optional: arg = " · " + L("script.arg.optional")
        case .required: arg = " · " + L("script.arg.required")
        }
        return "\(s.url.lastPathComponent) · \(mode)\(arg)"
    }
}
