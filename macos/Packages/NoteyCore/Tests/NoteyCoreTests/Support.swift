import Foundation
import NoteyCore

/// The shared spec folder: SPEC_ROOT if set, else `spec/` found by walking up from this file.
func specRoot() -> URL {
    if let p = ProcessInfo.processInfo.environment["SPEC_ROOT"] { return URL(fileURLWithPath: p) }
    var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    for _ in 0..<8 {
        let candidate = dir.appendingPathComponent("spec")
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("fixtures").path) { return candidate }
        dir = dir.deletingLastPathComponent()
    }
    fatalError("cannot find spec/")
}

func fixture(_ name: String) -> [UInt8] {
    let url = specRoot().appendingPathComponent("fixtures/encodings").appendingPathComponent(name)
    return [UInt8](try! Data(contentsOf: url))
}

func enc(_ s: String) -> TextEncoding { TextEncoding(name: s)! }
