import AppKit
import PasswordManagerCore
import SwiftUI

struct StrengthMeter: View {
    let password: String

    var body: some View {
        let strength = PasswordStrength.evaluate(password)
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(index <= strength.score ? color(for: strength.score) : Color.secondary.opacity(0.2))
                        .frame(width: 22, height: 5)
                }
            }
            Text(strength.label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("強さ: \(strength.label)")
    }

    func color(for score: Int) -> Color {
        switch score {
        case 0: return .red
        case 1: return .orange
        case 2: return .yellow
        default: return .green
        }
    }
}

struct RevealableField: View {
    let title: String
    @Binding var text: String
    @State var revealed = false

    var body: some View {
        HStack {
            Group {
                if revealed {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .font(.body.monospaced())
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(revealed ? "隠す" : "表示する")
        }
    }
}

struct FieldRow: View {
    @EnvironmentObject var model: AppModel
    let label: String
    let value: String
    var concealed = false
    var monospaced = false
    var openURL: URL? = nil
    @State var revealed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(concealed && !revealed ? String(repeating: "•", count: 12) : value)
                    .font(concealed || monospaced ? .body.monospaced() : .body)
                    .textSelection(.enabled)
                    .lineLimit(revealed ? nil : 3)
            }
            Spacer()
            if concealed {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                }
                .help(revealed ? "隠す" : "表示する")
            }
            if let openURL {
                Button {
                    NSWorkspace.shared.open(openURL)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                }
                .help("ブラウザで開く")
            }
            Button {
                copyValue()
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .help("コピー（\(model.clipboardSeconds)秒後に消す）")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        .contextMenu {
            Button("コピー") { copyValue() }
            if concealed || monospaced {
                Button("大きく表示") { model.showLargeType(label, value) }
            }
        }
    }

    func copyValue() {
        if let id = model.selectedItemID {
            model.copy(value, from: id)
        } else {
            model.copy(value)
        }
    }
}

struct LargeTypeView: View {
    @Environment(\.dismiss) var dismiss
    let request: LargeTypeRequest

    var body: some View {
        VStack(spacing: 16) {
            Text(request.label)
                .font(.headline)
            Grid(horizontalSpacing: 4, verticalSpacing: 10) {
                ForEach(Array(LargeType.rows(for: request.value).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row) { cell in
                            VStack(spacing: 2) {
                                Text(cell.character)
                                    .font(.system(size: 40, weight: .medium, design: .monospaced))
                                    .foregroundStyle(color(cell.kind))
                                Text("\(cell.position)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minWidth: 34)
                        }
                    }
                }
            }
            .textSelection(.disabled)
            HStack(spacing: 12) {
                legend("文字", .letter)
                legend("数字", .digit)
                legend("記号", .symbol)
            }
            .font(.caption)
            Button("閉じる") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(minWidth: 360)
    }

    func legend(_ title: String, _ kind: LargeTypeKind) -> some View {
        Text(title).foregroundStyle(color(kind))
    }

    func color(_ kind: LargeTypeKind) -> Color {
        switch kind {
        case .letter: return .primary
        case .digit: return .blue
        case .symbol: return .orange
        case .space: return .secondary
        }
    }
}

struct TOTPRow: View {
    @EnvironmentObject var model: AppModel
    let configuration: TOTPConfiguration

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = configuration.code(at: context.date)
            let remaining = configuration.secondsRemaining(at: context.date)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ワンタイムパスワード")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(formatted(code))
                        .font(.title3.monospacedDigit())
                        .textSelection(.enabled)
                }
                Spacer()
                ProgressView(value: Double(remaining), total: Double(configuration.period))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                Text("\(remaining)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= 5 ? Color.red : Color.secondary)
                    .frame(width: 20)
                Button {
                    model.copy(code)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("コピー")
            }
            .padding(.vertical, 4)
        }
    }

    func formatted(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}

struct ErrorBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let message = model.errorMessage {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    model.errorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("閉じる")
            }
            .padding(10)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct ItemIcon: View {
    @EnvironmentObject var model: AppModel
    let item: Item
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let data = model.siteIcon(for: item), let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.14)
            } else {
                Image(systemName: item.category.symbolName)
                    .font(size >= 40 ? .title : .body)
            }
        }
        .frame(width: size, height: size)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: size * 0.22))
    }
}
