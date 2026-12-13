// The VPN password and 2FA secret, sealed to a key in the Mac's Secure Enclave. Only Touch ID (or the Mac
// password) unlocks that key, so no other program can read them, and macOS never shows a Keychain prompt.
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// A P-256 key that can agree on a shared secret: the Secure Enclave key in the app, a software key in tests.
protocol SecretKey {
    var publicKey: P256.KeyAgreement.PublicKey { get }
    func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

enum SecretError: Error { case malformed, noKey }

private func symmetricKey(_ shared: SharedSecret) -> SymmetricKey {
    shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("IPGuard VPN secret v1".utf8), outputByteCount: 32)
}

/// Seals `plaintext` so that only the holder of `recipient`'s private key can open it: a one-time key pair,
/// key agreement, HKDF-SHA256, AES-GCM. Format: the one-time public key (65 bytes, x9.63), then the AES-GCM box.
func sealSecret(_ plaintext: Data, to recipient: P256.KeyAgreement.PublicKey) throws -> Data {
    let once = P256.KeyAgreement.PrivateKey()
    let box = try AES.GCM.seal(plaintext, using: symmetricKey(try once.sharedSecretFromKeyAgreement(with: recipient)))
    guard let combined = box.combined else { throw SecretError.malformed }
    return once.publicKey.x963Representation + combined
}

func openSecret(_ sealed: Data, with key: SecretKey) throws -> Data {
    guard sealed.count > 65 + 28 else { throw SecretError.malformed }
    let once = try P256.KeyAgreement.PublicKey(x963Representation: sealed.prefix(65))
    let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(65))
    return try AES.GCM.open(box, using: symmetricKey(try key.agree(with: once)))
}

/// One sealed file per secret ("password", "totp") in `dir`, readable by this user only.
struct SecretFiles {
    let dir: URL
    private func url(_ name: String) -> URL { dir.appendingPathComponent("\(name).sealed") }

    func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

    func save(_ name: String, _ value: String, to publicKey: P256.KeyAgreement.PublicKey) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try sealSecret(Data(value.utf8), to: publicKey)
        let tmp = dir.appendingPathComponent(".\(name).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        _ = try FileManager.default.replaceItemAt(url(name), withItemAt: tmp)
    }

    func open(_ name: String, with key: SecretKey) throws -> String {
        String(decoding: try openSecret(try Data(contentsOf: url(name)), with: key), as: UTF8.self)
    }

    func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    func deleteAll() { try? FileManager.default.removeItem(at: dir) }
}

/// The Secure Enclave key. Its blob (`vpn-key` in the secrets folder) is useless anywhere but in this Mac's
/// Secure Enclave, and using the key needs Touch ID or the Mac password (`.userPresence`).
struct EnclaveKey: SecretKey {
    let key: SecureEnclave.P256.KeyAgreement.PrivateKey
    var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
    func agree(with other: P256.KeyAgreement.PublicKey) throws -> SharedSecret { try key.sharedSecretFromKeyAgreement(with: other) }

    static func blobURL(_ dir: URL) -> URL { dir.appendingPathComponent("vpn-key") }

    /// The key, created the first time. `context`: a Touch ID check already passed, so using the key asks
    /// nothing more. Without one, only the public key may be used (sealing needs nothing else).
    static func load(dir: URL, context: LAContext? = nil) throws -> EnclaveKey {
        let blob = blobURL(dir)
        if let data = try? Data(contentsOf: blob) {
            return EnclaveKey(key: try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data, authenticationContext: context))
        }
        var err: Unmanaged<CFError>?
        guard SecureEnclave.isAvailable,
              let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                           [.privateKeyUsage, .userPresence], &err) else { throw SecretError.noKey }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access, authenticationContext: context)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: blob.path, contents: key.dataRepresentation, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return EnclaveKey(key: key)
    }
}

/// The credentials for the sign-in, which openconnect runs as a separate process: in a temporary file only this
/// user can read (its path goes in IPL_VPN_CREDENTIALS). The app deletes it as soon as the sign-in ends.
func writeVPNCredentials(user: String, password: String, totp: String?) throws -> String {
    var fields = ["user": user, "password": password]
    if let totp { fields["totp"] = totp }
    let path = NSTemporaryDirectory() + "vpn-credentials-\(UUID().uuidString)"
    guard FileManager.default.createFile(atPath: path, contents: try JSONSerialization.data(withJSONObject: fields),
                                         attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
    return path
}

func readVPNCredentials(_ path: String) -> (user: String, password: String, totp: String?)? {
    guard let data = FileManager.default.contents(atPath: path),
          let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
          let user = j["user"], let password = j["password"] else { return nil }
    return (user, password, j["totp"])
}
