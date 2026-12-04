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
        .task(id: model.contents.revision) { await model.refreshSiteIcons() }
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
            ItemEditView(item: Item(category: category, title: "", folderID: model.selectedFolderID), isNew: true)
                .environmentObject(model)
        }
        .sheet(item: $model.largeType) { request in
            LargeTypeView(request: request)
        }
        .sheet(isPresented: $model.showingReceiveShare) {
            ReceiveShareView()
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
            FolderSection()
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
            .toolbar {
                ToolbarItem {
                    Menu {
                        Picker("並べ方", selection: $model.itemSort) {
                            ForEach(ItemSort.allCases, id: \.self) { order in
                                Text(order.label).tag(order)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("並べ方", systemImage: "arrow.up.arrow.down")
                    }
                    .help("並べ方（\(model.itemSort.label)）")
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
            ItemIcon(item: item)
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
            Button("ユーザー名をコピー") { model.copy(item.username, from: item.id) }
        }
        if !item.password.isEmpty {
            Button("パスワードをコピー") { model.copy(item.password, from: item.id) }
            if item.category != .sshKey {
                Button("パスワードを大きく表示") { model.showLargeType("\(item.title) のパスワード", item.password) }
            }
        }
        if let totp = TOTPConfiguration(parsing: item.totp) {
            Button("ワンタイムパスワードをコピー") { model.copy(totp.code(at: Date()), from: item.id) }
        }
        Divider()
        if item.isDeleted {
            Button("元に戻す") { model.restoreFromTrash(item.id) }
            Button("完全に削除", role: .destructive) { model.deletePermanently(item.id) }
        } else if item.isArchived {
            Button("アーカイブから戻す") { model.setArchived(item.id, false) }
            Button("複製") { model.duplicate(item.id) }
            Button("削除", role: .destructive) { model.moveToTrash(item.id) }
        } else {
            Button(item.favorite ? "お気に入りから外す" : "お気に入りにする") { model.toggleFavorite(item.id) }
            Button("複製") { model.duplicate(item.id) }
            if !model.contents.folders.isEmpty {
                Menu("フォルダに移す") {
                    let current = model.contents.normalizedFolderID(item.folderID)
                    Button(Folder.personalName) { model.moveItem(item.id, toFolder: nil) }
                        .disabled(current == nil)
                    ForEach(model.contents.sortedFolders) { folder in
                        Button(folder.name) { model.moveItem(item.id, toFolder: folder.id) }
                            .disabled(current == folder.id)
                    }
                }
            }
            Button("アーカイブに移す") { model.setArchived(item.id, true) }
            Button("削除", role: .destructive) { model.moveToTrash(item.id) }
        }
    }
}

struct FolderSection: View {
    @EnvironmentObject var model: AppModel
    @State var creating = false
    @State var renaming: Folder?
    @State var name = ""

    var body: some View {
        Section {
            if !model.contents.folders.isEmpty {
                Label(Folder.personalName, systemImage: "person")
                    .badge(model.contents.items(inFolder: nil).count)
                    .tag(SidebarSelection.folder(nil))
                ForEach(model.contents.sortedFolders) { folder in
                    Label(folder.name, systemImage: folder.autofill && folder.agents ? "folder" : "folder.badge.minus")
                        .badge(model.contents.items(inFolder: folder.id).count)
                        .tag(SidebarSelection.folder(folder.id))
                        .help(FolderHelp.text(folder))
                        .contextMenu {
                            Button("名前を変える…") {
                                name = folder.name
                                renaming = folder
                            }
                            Toggle("Chrome の自動入力に出す", isOn: Binding(
                                get: { folder.autofill },
                                set: { model.setFolderAutofill(folder.id, $0) }
                            ))
                            Toggle("AI エージェントに使わせる", isOn: Binding(
                                get: { folder.agents },
                                set: { model.setFolderAgents(folder.id, $0) }
                            ))
                            Divider()
                            Button("フォルダを削除", role: .destructive) { model.deleteFolder(folder.id) }
                                .disabled(!model.contents.items(inFolder: folder.id).isEmpty || model.contents.archivedItems.contains { $0.folderID == folder.id })
                        }
                }
            }
        } header: {
            HStack {
                Text("フォルダ")
                Spacer()
                Button {
                    name = ""
                    creating = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("新しいフォルダ")
            }
        }
        .alert("新しいフォルダ", isPresented: $creating) {
            TextField("名前", text: $name)
            Button("作る") { model.createFolder(named: name) }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("仕事やプロジェクトごとに項目を分ける。CLI では pm://フォルダ/項目/フィールド で指せる。")
        }
        .alert("フォルダの名前を変える", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名前", text: $name)
            Button("変える") {
                if let folder = renaming { model.renameFolder(folder.id, to: name) }
                renaming = nil
            }
            Button("キャンセル", role: .cancel) { renaming = nil }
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
            if let score = WatchtowerScore.compute(model.contents.items, report: report) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(score.value)")
                        .font(.largeTitle.bold())
                        .foregroundStyle(score.value >= 700 ? Color.green : score.value >= 500 ? Color.orange : Color.red)
                    Text("/ \(WatchtowerScore.maximum)・\(score.label)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("パスワード \(score.counted)件の強さ・使い回し・漏えいから計算")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                summary("漏えい", report.compromised.count)
                summary("使い回し", Set(report.reused.flatMap { $0 }).count)
                summary("弱い", report.weak.count)
                summary("http", report.unsecuredWebsites.count)
                summary("期限", report.expired.count + report.expiringSoon.count)
                summary("2段階", report.twoFactorAvailable.count)
                summary("サイト", report.breachedSites.count)
            }
            if report.ignoredCount > 0 {
                Text("ほかに \(report.ignoredCount)件の項目で警告を無視している。項目を開くと戻せる")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            HStack {
                switch model.siteBreachCheck {
                case .notRun:
                    Text(model.breachedSites == nil ? "サイトの漏えいの確認はまだ" : "サイトの漏えい: 前に取った一覧で確認")
                        .foregroundStyle(.secondary)
                case .running:
                    ProgressView().controlSize(.small)
                case .finished(let date):
                    Text("サイトの漏えいの一覧: \(date.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary)
                case .failed(let message):
                    Text(message).foregroundStyle(.red).lineLimit(2)
                }
                if model.breachedSites != nil, let home = URL(string: BreachedSites.homepage) {
                    Link("出典: \(BreachedSites.source)（\(BreachedSites.license)）", destination: home)
                }
                Spacer()
                Button("サイトの漏えいを確認") {
                    Task { await model.checkSiteBreaches() }
                }
                .disabled(isSiteBreachRunning)
                .help("Have I Been Pwned から、漏えいがあったサイトの一覧を丸ごと取って手元で照らし合わせる。保管庫の中身は送らない。漏えいの日より前から同じパスワードのログインを知らせる。一覧は7日間使い回す")
            }
            .font(.caption)
        }
        .padding(12)
    }

    var isRunning: Bool {
        if case .running = model.breachCheck { return true }
        return false
    }

    var isSiteBreachRunning: Bool {
        if case .running = model.siteBreachCheck { return true }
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

enum FolderHelp {
    static func text(_ folder: Folder) -> String {
        let hidden = [folder.autofill ? nil : "Chrome", folder.agents ? nil : "AI エージェント"].compactMap { $0 }
        return hidden.isEmpty ? folder.name : "\(folder.name)（\(hidden.joined(separator: "・"))には出さない）"
    }
}
