// Time-based one-time codes (RFC 6238), as an authenticator app computes them.
import CommonCrypto
import Foundation

enum TOTPAlgorithm: Equatable { case sha1, sha256, sha512 }

private let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

/// Base32 (RFC 4648) to bytes. Case, spaces, dashes and "=" padding are ignored; nil for anything else.
func base32Decode(_ s: String) -> Data? {
    var bits = 0, value = 0
    var out = Data()
    for ch in s.uppercased() where ch != " " && ch != "-" && ch != "=" {
        guard let i = base32Alphabet.firstIndex(of: ch) else { return nil }
        value = (value << 5) | i
        bits += 5
        if bits >= 8 {
            bits -= 8
            out.append(UInt8((value >> bits) & 0xFF))
        }
    }
    return out.isEmpty ? nil : out
}

/// Bytes to base32, without padding.
func base32Encode(_ d: Data) -> String {
    var bits = 0, value = 0
    var out = ""
    for byte in d {
        value = (value << 8) | Int(byte)
        bits += 8
        while bits >= 5 {
            bits -= 5
            out.append(base32Alphabet[(value >> bits) & 31])
        }
    }
    if bits > 0 { out.append(base32Alphabet[(value << (5 - bits)) & 31]) }
    return out
}

/// The code for `time`, in 30-second steps.
func totp(secret: Data, time: Date = Date(), digits: Int = 6, algorithm: TOTPAlgorithm = .sha1) -> String {
    var counter = UInt64(max(0, time.timeIntervalSince1970) / 30).bigEndian
    let (alg, length): (CCHmacAlgorithm, Int) = {
        switch algorithm {
        case .sha1: return (CCHmacAlgorithm(kCCHmacAlgSHA1), Int(CC_SHA1_DIGEST_LENGTH))
        case .sha256: return (CCHmacAlgorithm(kCCHmacAlgSHA256), Int(CC_SHA256_DIGEST_LENGTH))
        case .sha512: return (CCHmacAlgorithm(kCCHmacAlgSHA512), Int(CC_SHA512_DIGEST_LENGTH))
        }
    }()
    var mac = [UInt8](repeating: 0, count: length)
    secret.withUnsafeBytes { key in
        CCHmac(alg, key.baseAddress, secret.count, &counter, MemoryLayout<UInt64>.size, &mac)
    }
    let offset = Int(mac[length - 1] & 0x0F)
    let code = (UInt32(mac[offset] & 0x7F) << 24) | (UInt32(mac[offset + 1]) << 16)
        | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
    var mod: UInt32 = 1
    for _ in 0..<digits { mod *= 10 }
    let s = String(code % mod)
    return String(repeating: "0", count: max(0, digits - s.count)) + s
}
