import Foundation

public struct EmergencyKit: Equatable, Sendable {
    public static let title = "Password Manager 緊急キット"
    public static let instructions = [
        "別の Mac や、この Mac を初期化したあとに保管庫を開くには、Secret Key とマスターパスワードの両方が要ります。",
        "この紙は Mac とは別の安全な場所（鍵のかかる引き出しや金庫）に保管してください。",
        "マスターパスワードは下の欄に手で書くか、書かずに覚えておきます。パソコンで書き込んで保存しないでください。",
        "Secret Key が漏れても、マスターパスワードがなければ保管庫は開けません。逆も同じです。",
    ]

    public let secretKey: String
    public let vaultPath: String
    public let createdAt: Date

    public init(secretKey: SecretKey, vaultPath: String, createdAt: Date) {
        self.secretKey = secretKey.formatted
        self.vaultPath = vaultPath
        self.createdAt = createdAt
    }

    public var dateText: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: createdAt)
    }

    public var fileName: String { "緊急キット-\(dateText).pdf" }

    public var text: String {
        """
        \(EmergencyKit.title)

        \(EmergencyKit.instructions.joined(separator: "\n"))

        Secret Key:
        \(secretKey)

        マスターパスワード:
        ________________________________

        保管庫の場所:
        \(vaultPath)

        作った日: \(dateText)

        """
    }
}

#if canImport(CoreText)
import CoreGraphics
import CoreText

extension EmergencyKit {
    public static let pageSize = CGSize(width: 595.28, height: 841.89)

    public func pdfData() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: EmergencyKit.pageSize)
        let info = [kCGPDFContextTitle as String: EmergencyKit.title, kCGPDFContextCreator as String: "Password Manager"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }
        context.beginPDFPage(nil)
        let margin: CGFloat = 56
        let width = box.width - margin * 2
        var top = box.height - margin

        func font(_ size: CGFloat, bold: Bool = false) -> CTFont {
            CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, "ja" as CFString)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        }

        func text(_ string: String, _ font: CTFont, gray: CGFloat = 0, at x: CGFloat = margin, width: CGFloat = width) -> CGFloat {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
            ]
            let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            let height = ceil(size.height)
            let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: x, y: top - height, width: width, height: height), transform: nil), nil)
            CTFrameDraw(frame, context)
            return height
        }

        func label(_ string: String) {
            top -= text(string, font(10, bold: true), gray: 0.35) + 6
        }

        top -= text(EmergencyKit.title, font(22, bold: true)) + 8
        top -= text("作った日 \(dateText)", font(10), gray: 0.35) + 20
        for line in EmergencyKit.instructions {
            top -= text("・" + line, font(11)) + 4
        }
        top -= 20

        label("SECRET KEY")
        let keyFont = CTFontCreateWithName("Menlo-Bold" as CFString, 17, nil)
        let keyBox = CGRect(x: margin, y: top - 48, width: width, height: 48)
        context.setFillColor(CGColor(gray: 0.93, alpha: 1))
        context.fill(keyBox)
        top -= 14
        _ = text(secretKey, keyFont, at: margin + 16, width: width - 32)
        top = keyBox.minY - 24

        label("マスターパスワード（手で書くか、覚えておく）")
        let passwordBox = CGRect(x: margin, y: top - 48, width: width, height: 48)
        context.setStrokeColor(CGColor(gray: 0.5, alpha: 1))
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.stroke(passwordBox)
        context.setLineDash(phase: 0, lengths: [])
        top = passwordBox.minY - 24

        label("保管庫の場所")
        top -= text(vaultPath, CTFontCreateWithName("Menlo-Regular" as CFString, 10, nil)) + 24

        label("メモ（保管した場所など）")
        for _ in 0..<3 {
            top -= 28
            context.move(to: CGPoint(x: margin, y: top))
            context.addLine(to: CGPoint(x: margin + width, y: top))
            context.strokePath()
        }

        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
#endif
