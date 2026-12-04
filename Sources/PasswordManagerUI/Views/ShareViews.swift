import AppKit
import PasswordManagerCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var pmshare: UTType { UTType(filenameExtension: ItemShare.fileExtension) ?? .data }
}

struct ShareFileView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var days = ItemShare.defaultDays
    @State private var includeFiles = true
    @State private var passphrase: String?
    @State private var savedName = ""
    @State private var working = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("「\(item.title)」を共有ファイルにする")
                .font(.headline)
            if let passphrase {
                Text("\(savedName) に保存しました。相手にはファイルと次の合言葉を、別々の手段で渡してください。")
                    .fixedSize(horizontal: false, vertical: true)
                Text(passphrase)
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("合言葉をコピー") { model.copy(passphrase) }
                    Spacer()
                    Button("閉じる") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Picker("開ける期間", selection: $days) {
                    Text("1日").tag(1)
                    Text("7日").tag(7)
                    Text("30日").tag(30)
                }
                if !item.attachments.isEmpty {
                    Toggle("添付したファイルも入れる", isOn: $includeFiles)
                }
                Text("合言葉で暗号化した1つのファイルにします。以前の値やほかの項目とのつながりは入れません。相手は Password Manager の「共有ファイルを開く…」か pm share open で開きます。期限を過ぎると開けなくなりますが、ファイル自体は消えません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Button("キャンセル") { dismiss() }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("保存…") { Task { await create() } }
                        .disabled(working)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
        .frame(width: 440)
    }

    func create() async {
        let panel = NSSavePanel()
        let name = item.title.isEmpty ? "共有" : item.title.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(name).\(ItemShare.fileExtension)"
        panel.allowedContentTypes = [.pmshare]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = true
        defer { working = false }
        do {
            let result = try await model.makeShareFile(for: item.id, days: days, includeFiles: includeFiles)
            try AppModel.writePrivate(result.data, to: url)
            savedName = url.lastPathComponent
            passphrase = result.passphrase
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct ReceiveShareView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var passphrase = ""
    @State private var working = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("共有ファイルを開く")
                .font(.headline)
            HStack {
                Text(file?.lastPathComponent ?? "ファイルを選んでいません")
                    .foregroundStyle(file == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("選ぶ…") { choose() }
            }
            TextField("合言葉", text: $passphrase)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
            Text("開いた項目は、いま選んでいるフォルダに入ります。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let failure {
                Text(failure).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("キャンセル") { dismiss() }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("開く") { Task { await receive() } }
                    .disabled(file == nil || passphrase.isEmpty || working)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 420)
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pmshare]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK { file = panel.url }
    }

    func receive() async {
        guard let file else { return }
        working = true
        defer { working = false }
        do {
            let data = try Data(contentsOf: file)
            if try await model.receiveShare(data, passphrase: passphrase) != nil {
                dismiss()
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}
