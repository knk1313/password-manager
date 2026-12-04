import PasswordManagerCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State var newCategory: ItemCategory?

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            ItemListView()
                .navigationSplitViewColumnWidth(min: 240, ideal: 300)
        } detail: {
            if let item = model.selectedItem {
                ItemDetailView(item: item)
                    .id(item.id)
            } else {
                ContentUnavailableView("項目を選んでください", systemImage: "key")
            }
        }
        .searchable(text: $model.searchText, placement: .sidebar, prompt: "検索")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    ForEach(ItemCategory.allCases) { category in
                        Button {
                            newCategory = category
                        } label: {
                            Label(category.displayName, systemImage: category.symbolName)
                        }
                    }
                } label: {
                    Label("新しい項目", systemImage: "plus")
                } primaryAction: {
                    newCategory = .login
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("新しい項目（⌘N）")
                Button {
                    model.lock()
                } label: {
                    Label("ロック", systemImage: "lock")
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .help("ロック（⇧⌘L）")
            }
        }
        .sheet(item: $newCategory) { category in
            ItemEditView(item: Item(category: category, title: ""), isNew: true)
                .environmentObject(model)
        }
        .safeAreaInset(edge: .bottom) {
            ErrorBanner()
                .padding(.horizontal)
                .padding(.bottom, model.errorMessage == nil ? 0 : 8)
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let report = model.watchtower
        List(selection: $model.sidebar) {
            Section {
                Label("すべての項目", systemImage: "square.grid.2x2")
                    .badge(model.contents.activeItems.count)
                    .tag(SidebarSelection.all)
                Label("お気に入り", systemImage: "star")
                    .tag(SidebarSelection.favorites)
            }
            Section("種類") {
                ForEach(ItemCategory.allCases) { category in
                    Label(category.displayName, systemImage: category.symbolName)
                        .tag(SidebarSelection.category(category))
                }
            }
            if !model.contents.allTags.isEmpty {
                Section("タグ") {
                    ForEach(model.contents.allTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag")
                            .tag(SidebarSelection.tag(tag))
                    }
                }
            }
            Section {
                Label("Watchtower", systemImage: "exclamationmark.shield")
                    .badge(report.issueCount)
                    .tag(SidebarSelection.watchtower)
                Label("アーカイブ", systemImage: "archivebox")
                    .tag(SidebarSelection.archive)
                Label("最近削除した項目", systemImage: "trash")
                    .badge(model.contents.deletedItems.count)
                    .tag(SidebarSelection.trash)
            }
        }
        .listStyle(.sidebar)
    }
}

struct ItemListView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let items = model.visibleItems
        let report = model.watchtower
        VStack(spacing: 0) {
            if model.sidebar == .watchtower {
                WatchtowerSummary(report: report)
                Divider()
            }
            if model.sidebar == .trash {
                TrashSummary()
                Divider()
            }
            List(selection: $model.selectedItemID) {
                ForEach(items) { item in
                    ItemRow(item: item, issues: report.issues(for: item.id))
                        .tag(item.id)
                        .contextMenu { ItemContextMenu(item: item) }
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView(
                        model.searchText.isEmpty ? "項目がありません" : "見つかりません",
                        systemImage: model.searchText.isEmpty ? "tray" : "magnifyingglass"
                    )
                }
            }
        }
    }
}

struct ItemRow: View {
    let item: Item
    var issues: [String] = []

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.category.symbolName)
                .frame(width: 28, height: 28)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.title.isEmpty ? "（無題）" : item.title)
                        .lineLimit(1)
                    if item.favorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                    }
                }
                Text(issues.isEmpty ? item.subtitle : issues.joined(separator: "・"))
                    .font(.caption)
                    .foregroundStyle(issues.isEmpty ? Color.secondary : Color.orange)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ItemContextMenu: View {
    @EnvironmentObject var model: AppModel
    let item: Item

    var body: some View {
        if !item.username.isEmpty {
            Button("ユーザー名をコピー") { model.copy(item.username) }
        }
        if !item.password.isEmpty {
            Button("パスワードをコピー") { model.copy(item.password) }
        }
        if let totp = TOTPConfiguration(parsing: item.totp) {
            Button("ワンタイムパスワードをコピー") { model.copy(totp.code(at: Date())) }
        }
        Divider()
        if item.isDeleted {
            Button("元に戻す") { model.restoreFromTrash(item.id) }
            Button("完全に削除", role: .destructive) { model.deletePermanently(item.id) }
        } else if item.isArchived {
            Button("アーカイブから戻す") { model.setArchived(item.id, false) }
            Button("削除", role: .destructive) { model.moveToTrash(item.id) }
        } else {
            Button(item.favorite ? "お気に入りから外す" : "お気に入りにする") { model.toggleFavorite(item.id) }
            Button("アーカイブに移す") { model.setArchived(item.id, true) }
            Button("削除", role: .destructive) { model.moveToTrash(item.id) }
        }
    }
}

struct TrashSummary: View {
    @EnvironmentObject var model: AppModel
    @State var confirmingEmpty = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("削除した項目は30日たつと完全に消える。自動入力や CLI、.env からは使えない。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("空にする", role: .destructive) { confirmingEmpty = true }
                .disabled(model.contents.deletedItems.isEmpty)
        }
        .padding(12)
        .confirmationDialog("最近削除した項目（\(model.contents.deletedItems.count)件）を完全に削除しますか？", isPresented: $confirmingEmpty) {
            Button("完全に削除", role: .destructive) { model.emptyTrash() }
        } message: {
            Text("元に戻せません。")
        }
    }
}

struct WatchtowerSummary: View {
    @EnvironmentObject var model: AppModel
    let report: WatchtowerReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                summary("漏えい", report.compromised.count)
                summary("使い回し", Set(report.reused.flatMap { $0 }).count)
                summary("弱い", report.weak.count)
                summary("http", report.unsecuredWebsites.count)
                summary("期限", report.expired.count + report.expiringSoon.count)
                summary("2段階", report.twoFactorAvailable.count)
            }
            HStack {
                switch model.breachCheck {
                case .notRun:
                    Text("漏えいの確認はまだ").foregroundStyle(.secondary)
                case .running(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                case .finished(let date):
                    Text("確認: \(date.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
                case .failed(let message):
                    Text(message).foregroundStyle(.red).lineLimit(2)
                }
                Spacer()
                Button("漏えいを確認") {
                    Task { await model.checkBreaches() }
                }
                .disabled(isRunning)
                .help("パスワードの SHA-1 の先頭5文字だけを Have I Been Pwned に送って調べる")
            }
            .font(.caption)
            HStack {
                switch model.twoFactorCheck {
                case .notRun:
                    Text(model.twoFactorDirectory == nil ? "2段階認証の確認はまだ" : "2段階認証: 前に取った一覧で確認")
                        .foregroundStyle(.secondary)
                case .running:
                    ProgressView().controlSize(.small)
                case .finished(let date):
                    Text("2段階認証の一覧: \(date.formatted(date: .abbreviated, time: .omitted))（\(TwoFactorDirectory.source)）")
                        .foregroundStyle(.secondary)
                case .failed(let message):
                    Text(message).foregroundStyle(.red).lineLimit(2)
                }
                Spacer()
                Button("2段階認証を確認") {
                    Task { await model.checkTwoFactor() }
                }
                .disabled(isTwoFactorRunning)
                .help("2fa.directory から、ワンタイムパスワードを使えるサイトの一覧を丸ごと取って手元で照らし合わせる。保管庫の中身は送らない。一覧は7日間使い回す")
            }
            .font(.caption)
        }
        .padding(12)
    }

    var isRunning: Bool {
        if case .running = model.breachCheck { return true }
        return false
    }

    var isTwoFactorRunning: Bool {
        if case .running = model.twoFactorCheck { return true }
        return false
    }

    func summary(_ label: String, _ count: Int) -> some View {
        VStack {
            Text("\(count)")
                .font(.title2.bold())
                .foregroundStyle(count > 0 ? Color.orange : Color.secondary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
