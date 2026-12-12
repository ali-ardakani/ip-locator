// Getting the 2FA secret in: typed text, an otpauth:// link, or a Google Authenticator export QR.
import CoreImage
import Foundation

struct OTPAccount: Equatable {
    var name: String
    var issuer: String
    var secret: Data
    var algorithm: TOTPAlgorithm
    var digits: Int
}

/// Every account found in `text`; [] when nothing usable is there.
func parseOTPText(_ text: String) -> [OTPAccount] {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.lowercased().hasPrefix("otpauth-migration://") { return parseMigration(t) }
    if t.lowercased().hasPrefix("otpauth://") { return parseOTPAuth(t).map { [$0] } ?? [] }
    // A bare secret: real ones are at least 80 bits (16 base32 characters).
    guard let secret = base32Decode(t), secret.count >= 10 else { return [] }
    return [OTPAccount(name: "", issuer: "", secret: secret, algorithm: .sha1, digits: 6)]
}

private func parseOTPAuth(_ s: String) -> OTPAccount? {
    guard let c = URLComponents(string: s), c.host?.lowercased() == "totp" else { return nil }
    let q = Dictionary((c.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    guard let secret = q["secret"].flatMap(base32Decode) else { return nil }
    let name = String(c.path.drop(while: { $0 == "/" }))
    let alg: TOTPAlgorithm = ["SHA256": .sha256, "SHA512": .sha512][q["algorithm"]?.uppercased() ?? ""] ?? .sha1
    return OTPAccount(name: name, issuer: q["issuer"] ?? "", secret: secret, algorithm: alg,
                      digits: Int(q["digits"] ?? "") ?? 6)
}

// MARK: Google Authenticator export: otpauth-migration://offline?data=<base64 protobuf>

private enum ProtoValue { case int(Int), bytes(Data) }

/// Top-level fields of a protobuf message, in order. nil when it is not valid protobuf.
private func protoFields(_ data: Data) -> [(Int, ProtoValue)]? {
    let b = [UInt8](data)
    var pos = 0
    func varint() -> Int? {
        var value = 0, shift = 0
        while pos < b.count, shift < 64 {
            let byte = b[pos]; pos += 1
            value |= Int(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }
    var out: [(Int, ProtoValue)] = []
    while pos < b.count {
        guard let key = varint() else { return nil }
        switch key & 7 {
        case 0: guard let v = varint() else { return nil }; out.append((key >> 3, .int(v)))
        case 2:
            guard let n = varint(), n >= 0, pos + n <= b.count else { return nil }
            out.append((key >> 3, .bytes(Data(b[pos..<pos + n])))); pos += n
        case 1: guard pos + 8 <= b.count else { return nil }; pos += 8
        case 5: guard pos + 4 <= b.count else { return nil }; pos += 4
        default: return nil
        }
    }
    return out
}

private func parseMigration(_ s: String) -> [OTPAccount] {
    guard let c = URLComponents(string: s),
          var b64 = c.queryItems?.first(where: { $0.name == "data" })?.value else { return [] }
    b64 = b64.replacingOccurrences(of: " ", with: "+")  // a "+" that was decoded as a space
    b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
    guard let payload = Data(base64Encoded: b64), let top = protoFields(payload) else { return [] }
    var out: [OTPAccount] = []
    for case (1, .bytes(let params)) in top {
        guard let f = protoFields(params) else { continue }
        var a = OTPAccount(name: "", issuer: "", secret: Data(), algorithm: .sha1, digits: 6)
        for (n, v) in f {
            switch (n, v) {
            case (1, .bytes(let d)): a.secret = d
            case (2, .bytes(let d)): a.name = String(decoding: d, as: UTF8.self)
            case (3, .bytes(let d)): a.issuer = String(decoding: d, as: UTF8.self)
            case (4, .int(let i)): a.algorithm = [2: .sha256, 3: .sha512][i] ?? .sha1
            case (5, .int(let i)): a.digits = i == 2 ? 8 : 6
            default: break
            }
        }
        if !a.secret.isEmpty { out.append(a) }
    }
    return out
}

// MARK: QR codes in images

/// The text of every QR code in the image (a screenshot, or a photo of another screen).
func readQRTexts(imageAt url: URL) -> [String] {
    guard let image = CIImage(contentsOf: url) else { return [] }
    return readQRTexts(in: image)
}

func readQRTexts(in image: CIImage) -> [String] {
    guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                    options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
    return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
}
