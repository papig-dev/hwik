import AppKit
import SwiftUI

/// 설정 창: 맥 표준 설정처럼 위쪽 도구 막대 탭(일반·클립보드·스니펫·창 관리·스크립트). 내용은 SwiftUI.
/// 휙은 Dock 아이콘 없는 앱이라 창을 띄울 때 앱을 앞으로 가져오고, 닫으면 다시 뒤로 비킨다.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    enum Tab: Int, CaseIterable {
        case general, clipboard, snippets, windows, scripts

        var title: String {
            switch self {
            case .general: return L("settings.tab.general")
            case .clipboard: return L("settings.tab.clipboard")
            case .snippets: return L("settings.tab.snippets")
            case .windows: return L("settings.tab.windows")
            case .scripts: return L("settings.tab.scripts")
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .clipboard: return "doc.on.clipboard"
            case .snippets: return "text.quote"
            case .windows: return "rectangle.split.2x1"
            case .scripts: return "terminal"
            }
        }
    }

    private let tabs = NSTabViewController()
    private var languageObserver: NSObjectProtocol?
    var onClose: (() -> Void)?

    init(model: SettingsModel, snippets: SnippetStore) {
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = [.allowUserInteraction]
        for tab in Tab.allCases {
            let root: AnyView
            switch tab {
            case .general: root = AnyView(GeneralSettingsView(model: model))
            case .clipboard: root = AnyView(ClipboardSettingsView(model: model))
            case .snippets: root = AnyView(SnippetSettingsView(store: snippets, model: model))
            case .windows: root = AnyView(WindowSettingsView(model: model))
            case .scripts: root = AnyView(ScriptSettingsView(model: model))
            }
            let host = NSHostingController(rootView: AnyView(LocalizedRoot { root }))
            host.sizingOptions = [.preferredContentSize]
            host.title = tab.title          // 창 제목 = 지금 탭(없으면 "무제")
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("HwikSettings")
        super.init(window: window)
        window.delegate = self
        languageObserver = NotificationCenter.default.addObserver(forName: L10n.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.relabelTabs()
        }
    }

    deinit { languageObserver.map(NotificationCenter.default.removeObserver) }

    /// 언어가 바뀌면 탭 이름·창 제목도(내용은 LocalizedRoot가 다시 그린다)
    private func relabelTabs() {
        for (i, item) in tabs.tabViewItems.enumerated() {
            guard let tab = Tab(rawValue: i) else { continue }
            item.label = tab.title
            item.viewController?.title = tab.title
        }
        window?.title = Tab(rawValue: tabs.selectedTabViewItemIndex)?.title ?? ""
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ tab: Tab) {
        L10n.shared.reloadUserPacks()          // 언어팩 파일을 넣었으면 목록에 나오게
        tabs.selectedTabViewItemIndex = tab.rawValue
        guard let window else { return }
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        // Dock 없는 앱: 창을 닫으면 원래 쓰던 앱이 다시 앞으로 오게 비킨다
        // (보이는 창 검사는 안 됨: 메뉴 막대 아이템 창이 늘 보인다)
        DispatchQueue.main.async { NSApp.deactivate() }
    }
}

/// 언어가 바뀌면 탭 내용을 통째로 다시 만든다(하위 뷰가 각자 L10n을 보지 않아도 되게)
struct LocalizedRoot<Content: View>: View {
    @ObservedObject private var l10n = L10n.shared
    let content: () -> Content

    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }

    var body: some View {
        content()
            .id(l10n.revision)
            .environment(\.locale, l10n.locale)
    }
}
