import Foundation

func runTOTPTests() {
    // RFC 6238 appendix B, SHA1, seed "12345678901234567890".
    let seed = Data("12345678901234567890".utf8)
    let b32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    checkEqual(base32Decode(b32), seed, "base32 decodes the RFC seed")
    checkEqual(base32Decode("gezd gnbv gy3t qojq gezd gnbv gy3t qojq"), seed, "base32 ignores case and spaces")
    checkEqual(base32Decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ===="), seed, "base32 ignores padding")
    check(base32Decode("not base32!") == nil, "base32 rejects invalid text")
    checkEqual(totp(secret: seed, time: Date(timeIntervalSince1970: 59), digits: 8), "94287082", "RFC 6238 t=59")
    checkEqual(totp(secret: seed, time: Date(timeIntervalSince1970: 1111111109), digits: 8), "07081804", "RFC 6238 t=1111111109")
    checkEqual(totp(secret: seed, time: Date(timeIntervalSince1970: 1234567890), digits: 8), "89005924", "RFC 6238 t=1234567890")
    checkEqual(totp(secret: seed, time: Date(timeIntervalSince1970: 59)), "287082", "6 digits by default")
    // SHA256 vector, seed "12345678901234567890123456789012".
    let seed256 = Data("12345678901234567890123456789012".utf8)
    checkEqual(totp(secret: seed256, time: Date(timeIntervalSince1970: 59), digits: 8, algorithm: .sha256), "46119246", "RFC 6238 SHA256 t=59")
}
