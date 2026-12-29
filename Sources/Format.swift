import Foundation

enum Fmt {
    private static func comma(_ s: String) -> String { s.replacingOccurrences(of: ".", with: ",") }

    static func cpu(_ v: Double?) -> String {
        guard let v else { return "…" }
        if v < 9.95 { return comma(String(format: "%.1f%%", v)) }
        return "\(Int(v.rounded()))%"
    }

    static func mem(_ bytes: UInt64?) -> String {
        guard let bytes else { return "…" }
        let mb = Double(bytes) / 1_048_576
        if mb < 1 { return "<1 MB" }
        if mb < 1000 { return "\(Int(mb.rounded())) MB" }
        return comma(String(format: "%.1f GB", mb / 1024))
    }

    static func gb(_ bytes: UInt64) -> String {
        comma(String(format: "%.1f", Double(bytes) / 1_073_741_824))
    }

    static func load(_ v: Double) -> String { comma(String(format: "%.1f", v)) }
}
