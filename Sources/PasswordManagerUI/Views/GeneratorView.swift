import PasswordManagerCore
import SwiftUI

struct GeneratorView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("generator.kind") var kindRaw = GeneratorOptions.Kind.random.rawValue
    @AppStorage("generator.length") var length = 24
    @AppStorage("generator.digits") var digits = true
    @AppStorage("generator.symbols") var symbols = true
    @AppStorage("generator.words") var wordCount = 4
    @AppStorage("generator.separator") var separator = "-"
    @AppStorage("generator.capitalize") var capitalize = true
    @AppStorage("generator.pinLength") var pinLength = 6
    @State var value = ""
    var useLabel = "コピー"
    var onUse: ((String) -> Void)? = nil

    var kind: GeneratorOptions.Kind { GeneratorOptions.Kind(rawValue: kindRaw) ?? .random }

    var options: GeneratorOptions {
        GeneratorOptions(
            kind: kind,
            length: kind == .pin ? pinLength : length,
            digits: digits,
            symbols: symbols,
            wordCount: wordCount,
            separator: separator,
            capitalize: capitalize
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(value.isEmpty ? " " : value)
                .font(.title3.monospaced())
                .textSelection(.enabled)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            StrengthMeter(password: value)
            Picker("種類", selection: $kindRaw) {
                Text("ランダム").tag(GeneratorOptions.Kind.random.rawValue)
                Text("覚えやすい").tag(GeneratorOptions.Kind.memorable.rawValue)
                Text("PIN").tag(GeneratorOptions.Kind.pin.rawValue)
            }
            .pickerStyle(.segmented)
            switch kind {
            case .random:
                Stepper("文字数: \(length)", value: $length, in: PasswordGenerator.lengthRange)
                Toggle("数字", isOn: $digits)
                Toggle("記号", isOn: $symbols)
            case .memorable:
                Stepper("単語数: \(wordCount)", value: $wordCount, in: PasswordGenerator.wordRange)
                Picker("区切り", selection: $separator) {
                    Text("-").tag("-")
                    Text(".").tag(".")
                    Text("_").tag("_")
                    Text("空白").tag(" ")
                }
                Toggle("大文字を混ぜる", isOn: $capitalize)
                Toggle("数字を足す", isOn: $digits)
            case .pin:
                Stepper("桁数: \(pinLength)", value: $pinLength, in: PasswordGenerator.pinRange)
            }
            HStack {
                Button {
                    regenerate()
                } label: {
                    Label("作り直す", systemImage: "arrow.clockwise")
                }
                Spacer()
                Button(useLabel) {
                    if let onUse {
                        onUse(value)
                    } else {
                        model.copyGenerated(value)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            if onUse == nil && model.phase == .unlocked && !model.generatedPasswords.isEmpty {
                Divider()
                GeneratedHistoryView()
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear(perform: regenerate)
        .onChange(of: options) { regenerate() }
    }

    func regenerate() {
        value = PasswordGenerator.generate(options)
    }
}
