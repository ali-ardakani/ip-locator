// Text shown in the window and the menus.
import Foundation

/// Download or upload speed, like "1.5 MB/s"; no traffic is "0 KB/s" (ByteCountFormatter would say "Zero KB").
func speed(_ bytesPerSecond: Double) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .decimal
    f.allowedUnits = [.useKB, .useMB, .useGB]
    f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: Int64(max(0, bytesPerSecond))) + "/s"
}
