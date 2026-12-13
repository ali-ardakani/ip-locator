import Foundation

/// Copies every setting saved under the preferences domain `oldID` (the app's bundle id before it was renamed)
/// into `to`, once: it marks `to` with "migratedFrom" and never copies again. Returns how many settings it copied.
@discardableResult
func migrateSettings(from oldID: String, to d: UserDefaults) -> Int {
    guard d.object(forKey: "migratedFrom") == nil else { return 0 }
    let keys = CFPreferencesCopyKeyList(oldID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
    var copied = 0
    for k in keys {
        if let v = CFPreferencesCopyValue(k as CFString, oldID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) {
            d.set(v, forKey: k)
            copied += 1
        }
    }
    d.set(oldID, forKey: "migratedFrom")
    return copied
}
