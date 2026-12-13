import CryptoKit
import Foundation

/// A software key in place of the Secure Enclave one: same interface, no Touch ID.
struct SoftwareKey: SecretKey {
    let key = P256.KeyAgreement.PrivateKey()
    var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
    func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret { try key.sharedSecretFromKeyAgreement(with: other) }
}

func runSecretStoreTests() {
    let k = SoftwareKey()
    // Sealing needs only the public key; opening needs the private one.
    let sealed = try! sealSecret(Data("pä ss\nword 🔑".utf8), to: k.publicKey)
    checkEqual((try? openSecret(sealed, with: k)).map { String(decoding: $0, as: UTF8.self) }, "pä ss\nword 🔑", "round trip")
    check(sealed.range(of: Data("word".utf8)) == nil, "the secret is not in the sealed bytes")
    check((try? openSecret(sealed, with: SoftwareKey())) == nil, "another key cannot open it")
    var tampered = sealed; tampered[tampered.count - 1] ^= 1
    check((try? openSecret(tampered, with: k)) == nil, "a changed byte is refused")
    check((try? openSecret(Data([1, 2, 3]), with: k)) == nil, "garbage is refused")
    check(try! sealSecret(Data("a".utf8), to: k.publicKey) != (try! sealSecret(Data("a".utf8), to: k.publicKey)), "each seal is different")

    // The files: one per secret, only this user can read them, gone on delete.
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("secrets-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SecretFiles(dir: dir)
    check(!store.has("password"), "nothing saved yet")
    check((try? store.save("password", "hunter2", to: k.publicKey)) != nil, "save")
    check(store.has("password") && !store.has("totp"), "only what was saved")
    let mode = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("password.sealed").path)[.posixPermissions]) as? Int
    checkEqual(mode, 0o600, "readable by this user only")
    checkEqual(try? store.open("password", with: k), "hunter2", "open")
    try? store.save("password", "new one", to: k.publicKey)
    checkEqual(try? store.open("password", with: k), "new one", "overwrite")
    store.deleteAll()
    check(!store.has("password") && !FileManager.default.fileExists(atPath: dir.path), "delete all")

    // The sign-in (a separate process) gets the credentials from the app in a file only this user can read.
    let path = try! writeVPNCredentials(user: "me@acme.com", password: "pä ss", totp: "JBSWY3DPEHPK3PXP")
    defer { try? FileManager.default.removeItem(atPath: path) }
    checkEqual((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? Int, 0o600, "credentials file: this user only")
    let c = readVPNCredentials(path)
    checkEqual(c?.user, "me@acme.com", "user")
    checkEqual(c?.password, "pä ss", "password")
    checkEqual(c?.totp, "JBSWY3DPEHPK3PXP", "2FA secret")
    let noCode = try! writeVPNCredentials(user: "u", password: "p", totp: nil)
    defer { try? FileManager.default.removeItem(atPath: noCode) }
    checkEqual(readVPNCredentials(noCode)?.totp, nil, "no 2FA")
    check(readVPNCredentials("/nonexistent/creds") == nil, "missing file")
}
