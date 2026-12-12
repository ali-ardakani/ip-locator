import CoreImage
import Foundation

// Protobuf by hand, as Google Authenticator writes its export (MigrationPayload).
private func varint(_ v: Int) -> Data {
    var v = v, d = Data()
    repeat { var b = UInt8(v & 0x7F); v >>= 7; if v > 0 { b |= 0x80 }; d.append(b) } while v > 0
    return d
}
private func field(_ n: Int, _ bytes: Data) -> Data { varint(n << 3 | 2) + varint(bytes.count) + bytes }
private func field(_ n: Int, int v: Int) -> Data { varint(n << 3) + varint(v) }
private func otpParams(secret: Data, name: String, issuer: String) -> Data {
    field(1, secret) + field(2, Data(name.utf8)) + field(3, Data(issuer.utf8))
        + field(4, int: 1) + field(5, int: 1) + field(6, int: 2)
}
func migrationURL(_ accounts: [(Data, String, String)]) -> String {
    let payload = accounts.reduce(Data()) { $0 + field(1, otpParams(secret: $1.0, name: $1.1, issuer: $1.2)) }
    let b64 = payload.base64EncodedString()
        .addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    return "otpauth-migration://offline?data=\(b64)"
}

/// A PNG of `text` as a QR code; optionally rotated, shrunk and on a grey background, like a phone photo.
func qrPNG(_ text: String, rotate degrees: CGFloat = 0, scale: CGFloat = 1) -> URL {
    let gen = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "M"])!
    var img = gen.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    if degrees != 0 || scale != 1 {
        img = img.transformed(by: CGAffineTransform(rotationAngle: degrees * .pi / 180).scaledBy(x: scale, y: scale))
        let pad = img.extent.insetBy(dx: -60, dy: -60)
        img = img.composited(over: CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: pad))
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("qr-\(UUID().uuidString).png")
    let ctx = CIContext()
    try! ctx.writePNGRepresentation(of: img, to: url, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    return url
}

func runOTPImportTests() {
    let plain = parseOTPText("JBSW Y3DP EHPK 3PXP")
    checkEqual(plain.count, 1, "plain base32 gives one account")
    checkEqual(plain.first?.secret, base32Decode("JBSWY3DPEHPK3PXP"), "plain base32 secret")
    checkEqual(plain.first?.algorithm, .sha1, "plain base32 is SHA1")
    checkEqual(plain.first?.digits, 6, "plain base32 is 6 digits")

    let uri = parseOTPText("otpauth://totp/Acme:me?secret=JBSWY3DPEHPK3PXP&issuer=Acme&digits=6")
    checkEqual(uri.first?.name, "Acme:me", "otpauth name")
    checkEqual(uri.first?.issuer, "Acme", "otpauth issuer")
    checkEqual(uri.first?.secret, base32Decode("JBSWY3DPEHPK3PXP"), "otpauth secret")

    let s1 = Data((1...20).map { UInt8($0) }), s2 = Data((21...40).map { UInt8($0) })
    let mig = migrationURL([(s1, "me@acme.com", "Acme"), (s2, "me@gmail.com", "Google")])
    let accounts = parseOTPText(mig)
    checkEqual(accounts.count, 2, "export with two accounts")
    checkEqual(accounts.first?.secret, s1, "first account secret")
    checkEqual(accounts.first?.issuer, "Acme", "first account issuer")
    checkEqual(accounts.last?.secret, s2, "second account secret")
    checkEqual(accounts.last?.name, "me@gmail.com", "second account name")

    checkEqual(parseOTPText("not a secret!!").count, 0, "garbage gives nothing")
    checkEqual(parseOTPText("ABC").count, 0, "too short to be a secret")

    checkEqual(readQRTexts(imageAt: qrPNG(mig)), [mig], "QR from a clean image")
    checkEqual(readQRTexts(imageAt: qrPNG(mig, rotate: 12, scale: 0.6)), [mig], "QR rotated and shrunk, like a photo")
    let blank = FileManager.default.temporaryDirectory.appendingPathComponent("blank-\(UUID().uuidString).png")
    try! CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200)),
                                            to: blank, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    checkEqual(readQRTexts(imageAt: blank), [], "no QR in a blank image")
}
