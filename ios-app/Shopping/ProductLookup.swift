import UIKit
import Vision

/// A packaged product identified from a photo.
struct Product: Equatable {
    var barcode: String?
    var brand = ""
    var name = ""              // product and variety, such as "Light Coconut Milk"
    var size = ""              // "13.5 fl oz"
    var imageURL: String?
    var source = ""            // where the details came from, for the credit line
}

/// Photo -> barcode (read on the phone) -> product details from Open Food Facts, then UPCitemdb.
/// Only the barcode number leaves the phone. If there's no barcode or no match,
/// the label's words are read on the phone so you can fill in the details.
enum ProductLookup {
    // Open Food Facts asks apps to name themselves; no personal contact details are sent.
    static let userAgent = "McElroyFamilyShopping/1.0 (private family iPhone app)"

    struct PhotoResult { var barcode: String?; var labelLines: [String] }

    static func readPhoto(_ image: UIImage) async -> PhotoResult {
        guard let cg = image.cgImage else { return PhotoResult(barcode: nil, labelLines: []) }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.ean13, .upce, .ean8, .code128]
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([codes, text])
            let barcode = (codes.results ?? []).compactMap(\.payloadStringValue).first { $0.allSatisfy(\.isNumber) }
            let lines = (text.results ?? [])
                .sorted { $0.boundingBox.height > $1.boundingBox.height }      // biggest words first
                .compactMap { $0.topCandidates(1).first?.string }
            return PhotoResult(barcode: barcode, labelLines: lines)
        }.value
    }

    static func lookup(_ barcode: String) async -> Product? {
        if let p = await openFoodFacts(barcode), !p.name.isEmpty { return p }
        return await upcItemDB(barcode)
    }

    private static func get(_ url: URL) async -> [String: Any]? {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: r),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func openFoodFacts(_ code: String) async -> Product? {
        let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=product_name,brands,quantity,image_front_url")!
        guard let p = await get(url)?["product"] as? [String: Any] else { return nil }
        let brand = (p["brands"] as? String ?? "").components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return Product(barcode: code, brand: brand, name: p["product_name"] as? String ?? "",
                       size: p["quantity"] as? String ?? "", imageURL: p["image_front_url"] as? String,
                       source: "Open Food Facts (CC BY-SA)")
    }

    static func upcItemDB(_ code: String) async -> Product? {
        let url = URL(string: "https://api.upcitemdb.com/prod/trial/lookup?upc=\(code)")!
        guard let item = (await get(url)?["items"] as? [[String: Any]])?.first else { return nil }
        let brand = item["brand"] as? String ?? ""
        var name = item["title"] as? String ?? ""
        if !brand.isEmpty, name.lowercased().hasPrefix(brand.lowercased()) {
            name = String(name.dropFirst(brand.count)).trimmingCharacters(in: .whitespaces)
        }
        var size = item["size"] as? String ?? ""
        if size.isEmpty, let m = name.firstMatch(of: #/(?i),?\s*(\d+(?:\.\d+)?\s*(?:fl\.?\s*oz|oz|lb|lbs|g|kg|ml|l|ct|count))\b.*$/#) {
            size = String(m.1)
            name = String(name[..<m.range.lowerBound])
        }
        let image = (item["images"] as? [String])?.first { $0.hasPrefix("https://") }
        return Product(barcode: code, brand: brand, name: name, size: size, imageURL: image, source: "UPCitemdb")
    }

    /// Best guess from the label when there's no barcode match: the biggest line is
    /// usually the brand or product name; a size like "13.5 FL OZ" is picked out.
    static func guess(from lines: [String], barcode: String?) -> Product {
        var p = Product(barcode: barcode, source: "Read from the label")
        let sizePattern = #/(?i)\b(\d+(?:\.\d+)?\s*(?:fl\.?\s*oz|oz|lb|lbs|g|kg|ml|l|ct|count))\b/#
        if let m = lines.lazy.compactMap({ $0.firstMatch(of: sizePattern) }).first { p.size = String(m.1) }
        let words = lines.filter { $0.contains(where: \.isLetter) && $0.firstMatch(of: sizePattern) == nil && $0.count >= 3 }
        if let first = words.first { p.brand = first.capitalized }
        if words.count > 1 { p.name = words[1].capitalized }
        return p
    }
}
