import UIKit
import Vision

/// Reads an aisle sign photo on the phone (Apple's text recognition; the photo isn't sent anywhere).
enum SignReader {
    struct Result { var aisle: String?; var sign: String? }

    static func read(_ image: UIImage) async -> Result {
        guard let cg = image.cgImage else { return Result() }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([request])
            let lines = (request.results ?? []).compactMap { o -> (text: String, height: CGFloat)? in
                guard let t = o.topCandidates(1).first?.string else { return nil }
                return (t, o.boundingBox.height)
            }
            return SignReader.parse(lines)
        }.value
    }

    /// The aisle is the number after "Aisle" (or else the biggest short number on the sign);
    /// the name is the other words, such as "Pasta, Rice, Sauces".
    static func parse(_ lines: [(text: String, height: CGFloat)]) -> Result {
        let all = lines.map(\.text).joined(separator: " ")
        var aisle: String?
        if let m = all.firstMatch(of: #/(?i)\baisle\s*(?:no\.?|#)?\s*(\d{1,2}[A-Za-z]?)\b/#) {
            aisle = String(m.1).uppercased()
        } else {
            let numbers = lines.filter { $0.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/\d{1,2}[A-Za-z]?/#) != nil }
            aisle = numbers.max { $0.height < $1.height }?.text.trimmingCharacters(in: .whitespaces).uppercased()
        }
        var words: [String] = []
        for (text, _) in lines {
            var t = text.replacing(#/(?i)\baisle\s*(?:no\.?|#)?\s*\d{0,2}[A-Za-z]?\b/#, with: " ")
            if let aisle { t = t.replacing(#/\b\d{1,2}[A-Za-z]?\b/#) { String($0.output) == aisle ? " " : String($0.output) } }
            t = t.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard t.count >= 3, t.contains(where: \.isLetter) else { continue }
            let pretty = t.lowercased().split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            if !words.contains(pretty) { words.append(pretty) }
        }
        return Result(aisle: aisle, sign: words.isEmpty ? nil : words.prefix(4).joined(separator: ", "))
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
