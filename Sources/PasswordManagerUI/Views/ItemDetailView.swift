import AppKit
import PasswordManagerCore
import SwiftUI

struct ItemDetailView: View {
    @EnvironmentObject var model: AppModel
    let item: Item
    @State var editing = false
    @State var sharing = false
    @State var confirmingDelete = false

    var body: some View {
        let findings = model.watchtower.findings(for: item.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let deletedAt = item.deletedAt, let purgeDate = item.purgeDate {
                    Label("\(deletedAt.formatted(date: .abbreviated, time: .shortened)) に削除した。\(purgeDate.formatted(date: .abbreviated, time: .omitted)) に完全に消える。", systemImage: "trash")
                        .foregroundStyle(.secondary)
                }
                if !findings.isEmpty {
                    HStack(spacing: 8) {
                        Label(findings.map(\.text).joined(separator: "・"), systemImage: "exclamationmark.shield.fill")
                            .foregroundStyle(.orange)
                        Menu("無視する") {
                            ForEach(findings, id: \.kind) { finding in
                                Button("「\(finding.kind.label)」を出さない") {
                                    model.setWatchtowerIgnored(item.id, finding.kind, true)
                                }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("直せない警告を、この項目だけ Watchtower に出さない")
                    }
                }
                if !item.watchtowerIgnored.isEmpty {
                    HStack(spacing: 8) {
                        Text("無視している警告: \(item.watchtowerIgnored.map(\.label).joined(separator: "・"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("戻す") { model.clearWatchtowerIgnores(item.id) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                if let breach = model.watchtower.siteBreach[item.id] {
                    HStack(spacing: 8) {
                        Text("\(breach.summary)があった。そのあとでこのパスワードを変えていないので、サイトで変えてから保存し直す。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let page = breach.page {
                            Link("詳しく（\(BreachedSites.source)）", destination: page)
                                .font(.caption)
                        }
                    }
                }
                if let site = model.watchtower.twoFactorSite[item.id] {
                    HStack(spacing: 8) {
                        Text("\(site) はワンタイムパスワードを使える。サイトで設定し、編集の「ワンタイムパスワード」に入れる。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let link = model.twoFactorDirectory?.documentation(for: site) {
                            Link("設定の手順", destination: link)
                                .font(.caption)
                        }
                    }
                }
                fields
                if !item.attachments.isEmpty {
                    GroupBox("ファイル") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(item.attachments) { attachment in
                                HStack {
                                    Image(systemName: "doc")
                                    Text(attachment.name).textSelection(.enabled)
                                    Text(attachment.sizeText).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("保存…") { model.exportAttachment(attachment) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                }
                if !item.notes.isEmpty {
                    GroupBox("メモ") {
                        Text(NotesText.attributed(item.notes))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(4)
                    }
                }
                if !item.tags.isEmpty {
                    HStack {
                        ForEach(item.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                }
                if !item.valueHistory.isEmpty {
                    ValueHistorySection(item: item)
                }
                if !item.versions.isEmpty {
                    VersionHistorySection(item: item)
                }
                if item.isActive || !model.contents.relatedItems(of: item.id).isEmpty {
                    RelatedItemsSection(item: item)
                }
                metadata
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .toolbar {
            ToolbarItemGroup {
                if let key = item.sshKey {
                    Button {
                        model.copy(key.authorizedKey)
                    } label: {
                        Label("公開鍵をコピー", systemImage: "key")
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("公開鍵をコピー（⇧⌘C）")
                } else if !item.password.isEmpty && item.category != .sshKey {
                    Button {
                        model.copy(item.password, from: item.id)
                    } label: {
                        Label("パスワードをコピー", systemImage: "key")
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("パスワードをコピー（⇧⌘C）")
                }
                if let totp = TOTPConfiguration(parsing: item.totp) {
                    Button {
                        model.copy(totp.code(at: Date()), from: item.id)
                    } label: {
                        Label("ワンタイムパスワードをコピー", systemImage: "clock")
                    }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .help("ワンタイムパスワードをコピー（⌥⌘C）")
                }
                if item.isDeleted {
                    Button {
                        model.restoreFromTrash(item.id)
                    } label: {
                        Label("元に戻す", systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("完全に削除", systemImage: "trash.slash")
                    }
                } else if item.isArchived {
                    Button {
                        model.setArchived(item.id, false)
                    } label: {
                        Label("戻す", systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        model.moveToTrash(item.id)
                    } label: {
                        Label("削除", systemImage: "trash")
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help("削除（⌘⌫）")
                } else {
                    if ItemShare.canShare(item) {
                        Button {
                            sharing = true
                        } label: {
                            Label("共有ファイルを作る", systemImage: "square.and.arrow.up")
                        }
                        .help("合言葉で暗号化した共有ファイルを作る")
                    }
                    let referenceFields = model.contents.referenceFields(for: item)
                    if !referenceFields.isEmpty {
                        Menu {
                            ForEach(referenceFields, id: \.field) { field in
                                Button(field.label) {
                                    model.copy(model.contents.reference(for: item, field: field.field).description)
                                }
                            }
                        } label: {
                            Label("参照をコピー", systemImage: "link")
                        }
                        .help(".env や pm run に書く参照（pm://項目/フィールド）をコピーする")
                    }
                    Button {
                        editing = true
                    } label: {
                        Label("編集", systemImage: "pencil")
                    }
                    .keyboardShortcut("e", modifiers: .command)
                    .help("編集（⌘E）")
                    Button(role: .destructive) {
                        model.moveToTrash(item.id)
                    } label: {
                        Label("削除", systemImage: "trash")
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help("削除（⌘⌫）")
                }
            }
        }
        .sheet(isPresented: $editing) {
            ItemEditView(item: item, isNew: false)
                .environmentObject(model)
        }
        .sheet(isPresented: $sharing) {
            ShareFileView(item: item)
                .environmentObject(model)
        }
        .confirmationDialog("「\(item.title)」を完全に削除しますか？", isPresented: $confirmingDelete) {
            Button("完全に削除", role: .destructive) { model.deletePermanently(item.id) }
        } message: {
            Text("元に戻せません。")
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            ItemIcon(item: item, size: 48)
            VStack(alignment: .leading) {
                Text(item.title)
                    .font(.title.bold())
                    .textSelection(.enabled)
                Text(model.contents.folders.isEmpty ? item.category.displayName : "\(item.category.displayName)・\(model.contents.folderName(of: item))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if item.isActive {
                Button {
                    model.toggleFavorite(item.id)
                } label: {
                    Image(systemName: item.favorite ? "star.fill" : "star")
                        .foregroundStyle(item.favorite ? Color.yellow : Color.secondary)
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                .help(item.favorite ? "お気に入りから外す" : "お気に入りにする")
            }
        }
    }

    @ViewBuilder
    var fields: some View {
        let hasFields = !item.username.isEmpty || !item.password.isEmpty || !item.urls.isEmpty
            || !item.totp.isEmpty || !item.customFields.isEmpty || item.signInWith != nil || item.passkey != nil
        if hasFields {
            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    if let signIn = item.signInWith {
                        HStack {
                            FieldRow(label: "サインイン", value: signIn.displayText)
                            if let login = model.contents.providerLogin(for: item) {
                                Button("\(signIn.provider.displayName) の項目") { model.selectedItemID = login.id }
                                    .buttonStyle(.link)
                            }
                        }
                        Divider()
                    }
                    if !item.username.isEmpty {
                        FieldRow(label: "ユーザー名", value: item.username)
                        Divider()
                    }
                    if let passkey = item.passkey {
                        HStack {
                            Image(systemName: "person.badge.key")
                                .foregroundStyle(.secondary)
                            FieldRow(label: "パスキー（\(passkey.rpID)）", value: passkey.displayName)
                        }
                        Text("作成: \(passkey.createdAt.formatted(date: .abbreviated, time: .omitted))。Chrome 拡張からサインインに使う")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)
                        Divider()
                    }
                    if item.category == .sshKey {
                        if let key = item.sshKey {
                            FieldRow(label: "公開鍵", value: key.authorizedKey, monospaced: true)
                            Divider()
                            FieldRow(label: "フィンガープリント", value: key.fingerprint, monospaced: true)
                            Divider()
                        } else {
                            Label("秘密鍵を読み取れません", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                                .padding(.vertical, 6)
                            Divider()
                        }
                        FieldRow(label: "秘密鍵", value: item.password, concealed: true, monospaced: true)
                        Divider()
                    } else if !item.password.isEmpty {
                        FieldRow(label: item.category.passwordLabel, value: item.password, concealed: true)
                        StrengthMeter(password: item.password)
                            .padding(.bottom, 6)
                        Divider()
                    }
                    if let totp = TOTPConfiguration(parsing: item.totp) {
                        TOTPRow(configuration: totp)
                        Divider()
                    }
                    ForEach(Array(item.urls.enumerated()), id: \.offset) { _, url in
                        FieldRow(label: "ウェブサイト", value: url, openURL: URL(string: url))
                        Divider()
                    }
                    ForEach(item.fieldGroups, id: \.section) { group in
                        if !group.section.isEmpty {
                            Text(group.section)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                        ForEach(group.fields) { field in
                            FieldRow(label: field.label, value: field.value, concealed: field.concealed, monospaced: true)
                            Divider()
                        }
                    }
                    if let connection = item.databaseURL {
                        FieldRow(label: "接続URL", value: connection, concealed: true, monospaced: true)
                        Divider()
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        let linked = model.contents.itemsSigningIn(with: item)
        if !linked.isEmpty {
            GroupBox("このアカウントでサインインするサービス（\(linked.count)）") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(linked) { service in
                        Button {
                            model.selectedItemID = service.id
                        } label: {
                            Label(service.title, systemImage: service.category.symbolName)
                        }
                        .buttonStyle(.link)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
        if let payload = item.wifiQRPayload, let image = QRCodeImage.make(payload) {
            GroupBox("参加用の QR コード") {
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 160, height: 160)
                    Text("iPhone や Android のカメラで読むと、このネットワークに参加できる。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(4)
            }
        }
    }

    var metadata: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("作成: \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
            Text("更新: \(item.updatedAt.formatted(date: .abbreviated, time: .shortened))")
            if !item.urls.isEmpty && item.autofill != .anywhere {
                Text("Chrome での入力: \(item.autofill.shortLabel)")
            }
            if let expiry = item.expiresAt {
                Text("期限: \(Expiry.describe(expiry, at: Date()))")
                    .foregroundStyle(Expiry.status(of: expiry, at: Date()) == .valid ? Color.secondary : Color.orange)
            }
            if let changed = item.passwordChangedAt {
                Text("パスワードの変更: \(changed.formatted(date: .abbreviated, time: .shortened))")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

struct ItemEditView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var draft: Item
    @State var tagsText: String
    @State var showGenerator = false
    @State var attachmentError: String?
    @State var otpProblem: String?
    let isNew: Bool

    init(item: Item, isNew: Bool) {
        var item = item
        if item.category == .login && item.urls.isEmpty {
            item.urls = [""]
        }
        if isNew && item.password.isEmpty && item.category == .sshKey {
            item.password = SSHKey(comment: item.title).openSSHPrivateKey
        } else if isNew && item.password.isEmpty && ![.secureNote, .apiCredential, .document].contains(item.category)
                    && !ItemTemplate.isForm(item.category) {
            item.password = PasswordGenerator.generate(GeneratorOptions())
        }
        if isNew && item.customFields.isEmpty {
            item.customFields = ItemTemplate.customFields(for: item.category)
        }
        _draft = State(initialValue: item)
        _tagsText = State(initialValue: item.tags.joined(separator: ", "))
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("タイトル", text: $draft.title)
                    if !model.contents.folders.isEmpty {
                        Picker("フォルダ", selection: $draft.folderID) {
                            Text(Folder.personalName).tag(UUID?.none)
                            ForEach(model.contents.sortedFolders) { folder in
                                Text(folder.name).tag(UUID?.some(folder.id))
                            }
                        }
                    }
                    if draft.category == .login {
                        signInSection
                    }
                    if let passkey = draft.passkey {
                        HStack {
                            Label("パスキー（\(passkey.rpID)・\(passkey.displayName)）", systemImage: "person.badge.key")
                            Spacer()
                            Button("外す", role: .destructive) { draft.passkey = nil }
                                .help("保存すると、このパスキーでサインインできなくなる。サイトの設定からも消しておく")
                        }
                    }
                    if [.login, .apiCredential, .database, .server].contains(draft.category) && draft.signInWith == nil {
                        TextField("ユーザー名", text: $draft.username)
                    }
                    if draft.category == .sshKey {
                        sshKeySection
                    } else if draft.category != .secureNote && draft.category != .document && !ItemTemplate.isForm(draft.category)
                                && draft.signInWith == nil {
                        HStack {
                            RevealableField(title: draft.category.passwordLabel, text: $draft.password)
                            Button {
                                showGenerator = true
                            } label: {
                                Image(systemName: "wand.and.stars")
                            }
                            .buttonStyle(.borderless)
                            .help("パスワードを作る")
                            .popover(isPresented: $showGenerator, arrowEdge: .trailing) {
                                GeneratorView(useLabel: "使う") { value in
                                    draft.password = value
                                    model.rememberGenerated(value, site: draft.urls.first { !$0.isEmpty })
                                    showGenerator = false
                                }
                                .environmentObject(model)
                            }
                        }
                        if !draft.password.isEmpty {
                            StrengthMeter(password: draft.password)
                        }
                    }
                } header: {
                    Label(draft.category.displayName, systemImage: draft.category.symbolName)
                }
                if draft.category == .login {
                    Section("ウェブサイト") {
                        ForEach(draft.urls.indices, id: \.self) { index in
                            HStack {
                                TextField("https://", text: urlBinding(index))
                                Button {
                                    if draft.urls.indices.contains(index) { draft.urls.remove(at: index) }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("この URL を外す")
                            }
                        }
                        Button("URL を足す") { draft.urls.append("") }
                        Picker("Chrome での入力", selection: $draft.autofill) {
                            ForEach(AutofillBehavior.allCases, id: \.self) { behavior in
                                Text(behavior.label).tag(behavior)
                            }
                        }
                    }
                    Section("ワンタイムパスワード") {
                        TextField("otpauth:// の URI か、設定用の鍵", text: $draft.totp)
                            .font(.body.monospaced())
                        if !draft.totp.isEmpty && TOTPConfiguration(parsing: draft.totp) == nil {
                            Text("読み取れない形です").font(.caption).foregroundStyle(.red)
                        }
                        HStack {
                            Button("画面の QR コードを読む") { readOneTimeCode(texts: nil) }
                                .help("サイトの設定画面に出ている QR コードを、画面から読み取る（初回は画面収録の許可が要る）")
                            Button("コピーした画像から読む") { readOneTimeCode(texts: QRCodeReader.scanPasteboard()) }
                        }
                        if let otpProblem {
                            Text(otpProblem).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                Section("フィールド") {
                    ForEach(draft.customFields) { field in
                        HStack {
                            TextField("セクション", text: fieldBinding(field.id, \.section))
                                .frame(maxWidth: 100)
                                .help("同じセクション名のフィールドを、詳細でまとめて見出しの下に出す")
                            TextField("名前", text: fieldBinding(field.id, \.label))
                                .frame(maxWidth: 160)
                            if field.concealed {
                                RevealableField(title: "値", text: fieldBinding(field.id, \.value))
                            } else {
                                TextField("値", text: fieldBinding(field.id, \.value))
                            }
                            Toggle("隠す", isOn: concealedBinding(field.id))
                                .toggleStyle(.checkbox)
                            Button {
                                draft.customFields.removeAll { $0.id == field.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("このフィールドを外す")
                        }
                    }
                    Button("フィールドを足す") {
                        draft.customFields.append(CustomField(label: "", value: ""))
                    }
                }
                Section("期限") {
                    Toggle("期限を付ける", isOn: expiryEnabled)
                    if let expiry = draft.expiresAt {
                        DatePicker("この日から使えない", selection: expiryDate, displayedComponents: .date)
                        Text("Watchtower が\(Expiry.warningDays)日前から知らせます（\(Expiry.describe(expiry, at: Date()))）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("ファイル") {
                    ForEach(draft.attachments) { attachment in
                        HStack {
                            Image(systemName: "doc")
                            Text(attachment.name)
                            Text(attachment.sizeText).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                draft.attachments.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("このファイルを外す")
                        }
                    }
                    Button("ファイルを添付…", action: chooseFiles)
                    if let message = attachmentError ?? limitProblem {
                        Text(message).font(.caption).foregroundStyle(.red)
                    }
                    Text("1つ\(Attachment.maxBytes / 1024 / 1024) MB まで、保管庫全体で\(Attachment.maxTotalBytes / 1024 / 1024) MB まで")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("タグ") {
                    TextField("カンマで区切る", text: $tagsText)
                }
                Section("メモ") {
                    TextEditor(text: $draft.notes)
                        .font(.body)
                        .frame(minHeight: 90)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew {
                    Text("保存すると、変わったパスワードは履歴に残ります")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || limitProblem != nil)
            }
            .padding()
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 640)
    }

    var signInProvider: Binding<SignInProvider?> {
        Binding(
            get: { draft.signInWith?.provider },
            set: { provider in
                guard let provider else {
                    draft.signInWith = nil
                    return
                }
                let account = draft.signInWith?.account ?? model.contents.accountSuggestions(for: provider).first ?? ""
                draft.signInWith = SignInWith(provider: provider, account: account)
                draft.password = ""
                draft.username = ""
            }
        )
    }

    var signInAccount: Binding<String> {
        Binding(
            get: { draft.signInWith?.account ?? "" },
            set: { draft.signInWith?.account = $0 }
        )
    }

    @ViewBuilder
    var signInSection: some View {
        Picker("サインイン方法", selection: signInProvider) {
            Text("パスワード").tag(SignInProvider?.none)
            ForEach(SignInProvider.allCases) { provider in
                Text(provider.displayName).tag(SignInProvider?.some(provider))
            }
        }
        if let provider = draft.signInWith?.provider {
            HStack {
                TextField("\(provider.displayName) のアカウント", text: signInAccount)
                let suggestions = model.contents.accountSuggestions(for: provider)
                if !suggestions.isEmpty {
                    Menu {
                        ForEach(suggestions, id: \.self) { account in
                            Button(account) { draft.signInWith?.account = account }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("保管庫にあるアカウントから選ぶ")
                }
            }
        }
    }

    var sshKeySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("秘密鍵（OpenSSH 形式）").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $draft.password)
                .font(.caption.monospaced())
                .frame(minHeight: 120)
            if let key = draft.sshKey {
                Text(key.fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
            } else if !draft.password.isEmpty {
                Text(sshKeyProblem).font(.caption).foregroundStyle(.red)
            }
            Button("新しい鍵を作る") {
                draft.password = SSHKey(comment: draft.title).openSSHPrivateKey
            }
        }
    }

    var sshKeyProblem: String {
        do {
            _ = try SSHKey(parsing: draft.password)
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    func urlBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { draft.urls.indices.contains(index) ? draft.urls[index] : "" },
            set: { if draft.urls.indices.contains(index) { draft.urls[index] = $0 } }
        )
    }

    func fieldBinding(_ id: UUID, _ keyPath: WritableKeyPath<CustomField, String>) -> Binding<String> {
        Binding(
            get: { draft.customFields.first { $0.id == id }?[keyPath: keyPath] ?? "" },
            set: { value in
                if let index = draft.customFields.firstIndex(where: { $0.id == id }) {
                    draft.customFields[index][keyPath: keyPath] = value
                }
            }
        )
    }

    func concealedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { draft.customFields.first { $0.id == id }?.concealed ?? true },
            set: { value in
                if let index = draft.customFields.firstIndex(where: { $0.id == id }) {
                    draft.customFields[index].concealed = value
                }
            }
        )
    }

    var expiryEnabled: Binding<Bool> {
        Binding(
            get: { draft.expiresAt != nil },
            set: { enabled in
                draft.expiresAt = enabled ? Expiry.day(Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()) : nil
            }
        )
    }

    var expiryDate: Binding<Date> {
        Binding(
            get: { draft.expiresAt ?? Date() },
            set: { draft.expiresAt = Expiry.day($0) }
        )
    }

    var limitProblem: String? {
        var next = model.contents
        if next.item(id: draft.id) == nil { next.add(draft) }
        do {
            try next.update(draft)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func readOneTimeCode(texts: [String]?) {
        otpProblem = nil
        let current = draft
        Task {
            do {
                let account = try await model.scanOneTimeCode(for: current, texts: texts)
                draft.totp = account.uri
                if draft.title.isEmpty { draft.title = account.displayName }
                if draft.username.isEmpty && draft.category == .login { draft.username = account.name }
            } catch {
                otpProblem = error.localizedDescription
            }
        }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = "保管庫に入れるファイルを選ぶ"
        guard panel.runModal() == .OK else { return }
        attachmentError = nil
        do {
            for url in panel.urls {
                let attachment = try Attachment(name: url.lastPathComponent, data: Data(contentsOf: url))
                if draft.attachments.contains(where: { $0.name == attachment.name }) {
                    throw AttachmentError.duplicate(attachment.name)
                }
                draft.attachments.append(attachment)
            }
        } catch {
            attachmentError = error.localizedDescription
        }
    }

    func save() {
        var item = draft
        item.title = item.title.trimmingCharacters(in: .whitespaces)
        item.urls = item.urls.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        item.customFields = item.customFields.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty }
        item.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        model.save(item)
        dismiss()
    }
}

struct ValueHistorySection: View {
    @EnvironmentObject var model: AppModel
    let item: Item
    @State var pending: FieldHistoryEntry?

    var body: some View {
        DisclosureGroup("以前の値（\(item.valueHistory.count)）") {
            ForEach(Array(item.valueHistory.enumerated()), id: \.offset) { _, entry in
                HStack(alignment: .firstTextBaseline) {
                    FieldRow(
                        label: entry.displayLabel + "・" + entry.replacedAt.formatted(date: .abbreviated, time: .shortened) + " まで",
                        value: entry.value,
                        concealed: true
                    )
                    if item.isActive {
                        Button("戻す") { pending = entry }
                            .help("この値に戻す（いまの値も履歴に残る）")
                    }
                }
            }
        }
        .confirmationDialog(
            "\(pending?.displayLabel ?? "")を前の値に戻しますか？",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { entry in
            Button("戻す") { model.restoreValue(entry, of: item.id) }
        } message: { _ in
            Text("いまの値は「以前の値」に残ります。")
        }
    }
}

struct VersionHistorySection: View {
    @EnvironmentObject var model: AppModel
    let item: Item
    @State var pending: ItemVersion?

    var body: some View {
        DisclosureGroup("以前の内容（\(item.versions.count)）") {
            ForEach(Array(item.versions.enumerated()), id: \.offset) { _, version in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version.replacedAt.formatted(date: .abbreviated, time: .shortened) + " まで")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(version.title)
                        if !version.username.isEmpty {
                            Text(version.username).foregroundStyle(.secondary)
                        }
                        let changed = version.changes(comparedWith: item)
                        if !changed.isEmpty {
                            Text("いまと違う: " + changed.joined(separator: "・"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if item.isActive && !version.changes(comparedWith: item).isEmpty {
                        Button("戻す") { pending = version }
                            .help("タイトル・ユーザー名・URL・メモ・タグをこの内容に戻す（いまの内容も残る）")
                    }
                }
            }
        }
        .confirmationDialog(
            "\(item.title) をこの内容に戻しますか？",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { version in
            Button("戻す") { model.restoreVersion(version, of: item.id) }
        } message: { _ in
            Text("パスワードなどの値はそのままです。いまの内容は「以前の内容」に残ります。")
        }
    }
}

enum NotesText {
    static func attributed(_ notes: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        guard var text = try? AttributedString(markdown: notes, options: options) else { return AttributedString(notes) }
        for run in text.runs {
            guard let link = run.link else { continue }
            let scheme = link.scheme?.lowercased()
            if scheme != "https" && scheme != "http" && scheme != "mailto" {
                text[run.range].link = nil
            }
        }
        return text
    }
}

struct RelatedItemsSection: View {
    @EnvironmentObject var model: AppModel
    let item: Item
    @State var picking = false

    var body: some View {
        let related = model.contents.relatedItems(of: item.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("関連する項目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if item.isActive {
                    Button("つなぐ…") { picking = true }
                        .buttonStyle(.borderless)
                        .help("サーバーと SSH キーのように、一緒に使う項目をつなぐ")
                }
            }
            ForEach(related) { other in
                HStack {
                    Button {
                        model.open(other.id)
                    } label: {
                        Label(other.title.isEmpty ? "（無題）" : other.title, systemImage: other.category.symbolName)
                    }
                    .buttonStyle(.link)
                    Text(other.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        model.unlink(item.id, other.id)
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("つながりを外す")
                }
            }
        }
        .sheet(isPresented: $picking) {
            RelatedItemPicker(item: item)
                .environmentObject(model)
        }
    }
}

struct RelatedItemPicker: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let item: Item
    @State var query = ""

    var candidates: [Item] {
        let linked = Set(item.relatedIDs)
        return model.contents.activeItems
            .filter { $0.id != item.id && !linked.contains($0.id) && $0.matches(query) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(item.title) につなぐ項目")
                .font(.headline)
            TextField("検索", text: $query)
                .textFieldStyle(.roundedBorder)
            List(candidates) { other in
                Button {
                    model.link(item.id, other.id)
                    dismiss()
                } label: {
                    ItemRow(item: other)
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
