import Foundation

/// Small (<= 2 KB) usage bodies shared by tests, the app's `--fixture <name>` launch argument and
/// demo mode. Times are absolute; demo mode pins the app clock to `referenceNow` so every state
/// renders exactly like the mockup (13:46 local in the mockup = 21:46Z).
public enum Fixtures {
    /// 2026-11-19T21:46:00Z
    public static let referenceNow = Date(timeIntervalSince1970: 1_795_124_760)

    /// `name` without extension; `.json` is tried first, then `.html`.
    public static func data(_ name: String) -> Data? {
        url(name).flatMap { try? Data(contentsOf: $0) }
    }

    public static func url(_ name: String) -> URL? {
        for ext in ["json", "html"] {
            if let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "usage") {
                return url
            }
        }
        return nil
    }

    public static var allNames: [String] {
        guard let dir = Bundle.module.url(forResource: "usage", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return files.map { ($0 as NSString).deletingPathExtension }.sorted()
    }
}
