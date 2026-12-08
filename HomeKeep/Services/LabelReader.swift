import UIKit
import Vision

/// Reads an appliance rating label (the sticker inside a fridge door, on a water heater, etc.)
/// and pulls out the brand, model and serial number.
enum LabelReader {
    struct Result: Equatable {
        var brand: String = ""
        var model: String = ""
        var serial: String = ""
        var lines: [String] = []
    }

    static func read(_ image: UIImage) async -> Result {
        let lines = await recognizeText(in: image)
        return parse(lines)
    }

    static func recognizeText(in image: UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = image.cgOrientation
        return await Task.detached(priority: .userInitiated) { () -> [String] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
            try? handler.perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }.value
    }

    static let knownBrands = [
        "Samsung", "LG", "Whirlpool", "GE", "Frigidaire", "Bosch", "KitchenAid", "Maytag", "Kenmore",
        "Electrolux", "Miele", "Sub-Zero", "Thermador", "Haier", "Rheem", "A.O. Smith", "Bradford White",
        "Carrier", "Trane", "Lennox", "Goodman", "Rinnai", "Navien", "Daikin", "Mitsubishi", "Amana", "Speed Queen"
    ]

    /// Finds "MODEL ..." / "M/N" and "SERIAL ..." / "S/N" values, and a known brand name.
    static func parse(_ lines: [String]) -> Result {
        var result = Result(lines: lines)
        let upper = lines.map { $0.uppercased() }

        for (index, line) in upper.enumerated() {
            if result.model.isEmpty, let value = value(after: ["MODEL NO", "MODEL NUMBER", "MODEL", "MOD.", "M/N"], in: line, original: lines[index]) {
                result.model = value
            } else if result.model.isEmpty, line.hasPrefix("MODEL"), index + 1 < lines.count {
                result.model = cleaned(lines[index + 1])
            }
            if result.serial.isEmpty, let value = value(after: ["SERIAL NO", "SERIAL NUMBER", "SERIAL", "SER.", "S/N"], in: line, original: lines[index]) {
                result.serial = value
            } else if result.serial.isEmpty, line.hasPrefix("SERIAL"), index + 1 < lines.count {
                result.serial = cleaned(lines[index + 1])
            }
        }

        let joined = upper.joined(separator: " ")
        if let brand = knownBrands.first(where: { joined.contains($0.uppercased()) }) {
            result.brand = brand
        }
        return result
    }

    private static func value(after keys: [String], in upperLine: String, original: String) -> String? {
        for key in keys {
            guard let range = upperLine.range(of: key) else { continue }
            let offset = upperLine.distance(from: upperLine.startIndex, to: range.upperBound)
            let rest = String(original.dropFirst(offset))
            let value = cleaned(rest)
            if value.count >= 4 { return value }
        }
        return nil
    }

    private static func cleaned(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        for junk in [":", "#", ".", "-", "NO", "No", "no"] where t.hasPrefix(junk) {
            t = String(t.dropFirst(junk.count)).trimmingCharacters(in: .whitespaces)
        }
        // Keep the first token that looks like a part number.
        let token = t.split(separator: " ").first.map(String.init) ?? t
        return token.trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-/")).inverted)
    }
}

extension UIImage {
    var cgOrientation: CGImagePropertyOrientation {
        switch imageOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
