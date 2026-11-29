import CryptoKit
import Foundation
import Security
import Testing
@testable import WilcoControl

/// Signs with an in-memory CryptoKit key, so tests need no keychain.
private struct CryptoKitSigner: CertificateSigner {
    let key = P256.Signing.PrivateKey()
    var publicKeyX963: Data { key.publicKey.x963Representation }
    func sign(_ message: Data) throws -> Data {
        try key.signature(for: message).derRepresentation
    }
}

/// A minimal DER reader for checking what the builder wrote.
private struct DERNode {
    var tag: UInt8
    /// The whole element: tag, length and content.
    var element: Data
    var content: Data

    /// Reads one element at the start of `data`; nil if it is malformed.
    static func read(_ data: Data) -> (DERNode, rest: Data)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        var index = 1
        var length = Int(bytes[index])
        index += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, bytes.count >= index + count else { return nil }
            length = 0
            for byte in bytes[index..<index + count] { length = length << 8 | Int(byte) }
            index += count
        }
        guard bytes.count >= index + length else { return nil }
        let node = DERNode(
            tag: bytes[0],
            element: Data(bytes[0..<index + length]),
            content: Data(bytes[index..<index + length])
        )
        return (node, Data(bytes[(index + length)...]))
    }

    /// The elements inside a constructed element.
    var children: [DERNode] {
        var out: [DERNode] = []
        var rest = content
        while !rest.isEmpty, let (node, next) = DERNode.read(rest) {
            out.append(node)
            rest = next
        }
        return out
    }
}

private func parseTime(_ node: DERNode) -> Date? {
    guard let text = String(data: node.content, encoding: .ascii) else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = node.tag == 0x17 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
    return formatter.date(from: text)
}

@Suite("Self-signed certificate")
struct SelfSignedCertificateTests {
    static let serial = Data([0x7F] + (1...15).map { UInt8($0) })
    static let notBefore = Date(timeIntervalSince1970: 1_795_000_000)  // late 2026

    private func make(_ signer: CryptoKitSigner = CryptoKitSigner(), notBefore: Date = notBefore, dnsName: String = "show-mac.local") throws -> Data {
        try SelfSignedCertificate.make(
            commonName: "Wilco on Show-Mac", dnsName: dnsName, notBefore: notBefore,
            serial: Self.serial, signer: signer
        )
    }

    /// tbsCertificate, signatureAlgorithm, signatureValue.
    private func parts(_ der: Data) throws -> (tbs: DERNode, algorithm: DERNode, signature: DERNode) {
        let (certificate, rest) = try #require(DERNode.read(der))
        #expect(rest.isEmpty)
        let children = certificate.children
        try #require(children.count == 3)
        return (children[0], children[1], children[2])
    }

    @Test func systemParsesCertificate() throws {
        let der = try make()
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        #expect(SecCertificateCopySubjectSummary(certificate) as String? == "Wilco on Show-Mac")
    }

    @Test func publicKeyMatches() throws {
        let signer = CryptoKitSigner()
        let der = try make(signer)
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        let key = try #require(SecCertificateCopyKey(certificate))
        let external = try #require(SecKeyCopyExternalRepresentation(key, nil) as Data?)
        #expect(external == signer.publicKeyX963)
    }

    @Test func signatureVerifies() throws {
        let der = try make()
        let (tbs, algorithm, signature) = try parts(der)
        #expect(algorithm.element == Data([0x30, 0x0A, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        #expect(signature.tag == 0x03)
        #expect(signature.content.first == 0x00)  // no unused bits
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        let key = try #require(SecCertificateCopyKey(certificate))
        let valid = SecKeyVerifySignature(
            key, .ecdsaSignatureMessageX962SHA256, tbs.element as CFData,
            signature.content.dropFirst() as CFData, nil
        )
        #expect(valid)
    }

    @Test func sanAndValidity() throws {
        let der = try make()
        let fields = try parts(der).tbs.children
        // version, serial, signature, issuer, validity, subject, spki, [3] extensions
        try #require(fields.count == 8)
        #expect(fields[0].element == Data([0xA0, 0x03, 0x02, 0x01, 0x02]))
        #expect(fields[1].content == Self.serial)
        #expect(fields[3].element == fields[5].element)

        let validity = fields[4].children
        try #require(validity.count == 2)
        #expect(validity.allSatisfy { $0.tag == 0x17 })
        let start = try #require(parseTime(validity[0]))
        let end = try #require(parseTime(validity[1]))
        #expect(start == Self.notBefore.addingTimeInterval(-86_400))
        // 825 days in all, back-dating included: macOS refuses a TLS server
        // certificate whose validity is longer (see `systemTrustsForTLS`).
        #expect(end.timeIntervalSince(start) == 825 * 86_400)

        #expect(fields[7].tag == 0xA3)
        let extensions = try #require(fields[7].children.first).children
        let sanOID = Data([0x06, 0x03, 0x55, 0x1D, 0x11])
        let san = try #require(extensions.first { $0.children.first?.element == sanOID })
        let sanValue = try #require(san.children.last)
        let names = try #require(DERNode.read(sanValue.content)).0.children
        #expect(names.map(\.tag) == [0x82])
        #expect(names.first?.content == Data("show-mac.local".utf8))

        let critical = extensions.filter { $0.children.count == 3 }.compactMap { $0.children.first?.element }
        #expect(Set(critical) == [Data([0x06, 0x03, 0x55, 0x1D, 0x13]), Data([0x06, 0x03, 0x55, 0x1D, 0x0F])])
    }

    @Test func extensionsInDetail() throws {
        let fields = try parts(try make()).tbs.children
        let extensions = try #require(fields.last?.children.first).children
        let values = Dictionary(
            extensions.compactMap { node -> (Data, Data)? in
                guard let oid = node.children.first, let value = node.children.last else { return nil }
                return (oid.content, value.content)
            },
            uniquingKeysWith: { first, _ in first }
        )
        #expect(values[Data([0x55, 0x1D, 0x13])] == Data([0x30, 0x00]))  // CA:FALSE
        #expect(values[Data([0x55, 0x1D, 0x0F])] == Data([0x03, 0x02, 0x07, 0x80]))  // digitalSignature
        #expect(values[Data([0x55, 0x1D, 0x25])] == Data([0x30, 0x0A, 0x06, 0x08, 0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01]))  // serverAuth
        let spki = fields[6].children
        #expect(spki.first?.element == Data([
            0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
            0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
        ]))
    }

    @Test func generalizedTimeFrom2050() throws {
        let der = try make(notBefore: Date(timeIntervalSince1970: 2_600_000_000))  // 2052
        let validity = try parts(der).tbs.children[4].children
        #expect(validity.map(\.tag) == [0x18, 0x18])
        #expect(validity.first?.content == Data("20520521141320Z".utf8))
        #expect(SecCertificateCreateWithData(nil, der as CFData) != nil)
    }

    @Test func derLengths() {
        let cases: [(Int, [UInt8])] = [
            (0, [0x00]), (127, [0x7F]), (128, [0x81, 0x80]), (255, [0x81, 0xFF]),
            (256, [0x82, 0x01, 0x00]), (65_536, [0x83, 0x01, 0x00, 0x00]),
        ]
        for (count, prefix) in cases {
            let encoded = DER.octetString(Data(count: count))
            #expect(encoded.prefix(1 + prefix.count) == Data([0x04] + prefix), "length \(count)")
            #expect(encoded.count == 1 + prefix.count + count)
        }
    }

    @Test func derIntegers() {
        #expect(DER.integer(Data([0x80])) == Data([0x02, 0x02, 0x00, 0x80]))
        #expect(DER.integer(Data([0x00, 0x00, 0x7F])) == Data([0x02, 0x01, 0x7F]))
        #expect(DER.integer(Data([0x00, 0x00, 0x80])) == Data([0x02, 0x02, 0x00, 0x80]))
        #expect(DER.integer(Data()) == Data([0x02, 0x01, 0x00]))
        #expect(DER.integer(Data([0x00])) == Data([0x02, 0x01, 0x00]))
    }

    @Test func derOIDs() {
        #expect(DER.oid([1, 2, 840, 10045, 4, 3, 2]) == Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        #expect(DER.oid([2, 5, 29, 17]) == Data([0x06, 0x03, 0x55, 0x1D, 0x11]))
    }

    @Test(arguments: ["", "show mac.local", "show_mac.local", "shöw.local", "a\u{0}b"])
    func rejectsBadDNSName(_ name: String) {
        #expect(throws: SelfSignedCertificate.Failure.self) { try make(dnsName: name) }
    }

    @Test func rejectsBadInputs() {
        let signer = CryptoKitSigner()
        #expect(throws: SelfSignedCertificate.Failure.self) {
            try SelfSignedCertificate.make(commonName: "", dnsName: "a.local", notBefore: Self.notBefore, serial: Self.serial, signer: signer)
        }
        #expect(throws: SelfSignedCertificate.Failure.self) {
            try SelfSignedCertificate.make(commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, days: 0, serial: Self.serial, signer: signer)
        }
        #expect(throws: SelfSignedCertificate.Failure.self) {
            try SelfSignedCertificate.make(commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, serial: Data(), signer: signer)
        }
        #expect(throws: SelfSignedCertificate.Failure.self) {
            try SelfSignedCertificate.make(commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, days: Int.max, serial: Self.serial, signer: signer)
        }
        #expect(throws: SelfSignedCertificate.Failure.badDays) {
            try SelfSignedCertificate.make(commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, days: 826, serial: Self.serial, signer: signer)
        }
    }

    /// A signer that signs with one key but reports another would make a
    /// certificate no client can verify.
    @Test func rejectsSignerWithAnotherPublicKey() {
        struct MismatchedSigner: CertificateSigner {
            let signing = P256.Signing.PrivateKey()
            let other = P256.Signing.PrivateKey()
            var publicKeyX963: Data { other.publicKey.x963Representation }
            func sign(_ message: Data) throws -> Data { try signing.signature(for: message).derRepresentation }
        }
        #expect(throws: SelfSignedCertificate.Failure.signerMismatch) {
            try SelfSignedCertificate.make(
                commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, serial: Self.serial,
                signer: MismatchedSigner()
            )
        }
    }

    /// A public key that is 65 bytes starting 04 but not a point on P-256.
    @Test func rejectsPublicKeyOffTheCurve() {
        struct OffCurveSigner: CertificateSigner {
            var publicKeyX963: Data { Data([0x04] + Array(repeating: 0x01, count: 64)) }
            func sign(_ message: Data) throws -> Data { Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x01]) }
        }
        #expect(throws: SelfSignedCertificate.Failure.badPublicKey) {
            try SelfSignedCertificate.make(
                commonName: "x", dnsName: "a.local", notBefore: Self.notBefore, serial: Self.serial,
                signer: OffCurveSigner()
            )
        }
    }

    /// The system's own TLS server check, with the certificate as its own
    /// anchor: the check a browser makes once the user accepts it. A
    /// validity of 826 days fails here with "certificate suspended".
    @Test func systemTrustsForTLS() throws {
        let der = try make()
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        var trust: SecTrust?
        let policy = SecPolicyCreateSSL(true, "show-mac.local" as CFString)
        #expect(SecTrustCreateWithCertificates(certificate, policy, &trust) == errSecSuccess)
        let made = try #require(trust)
        #expect(SecTrustSetAnchorCertificates(made, [certificate] as CFArray) == errSecSuccess)
        #expect(SecTrustSetAnchorCertificatesOnly(made, true) == errSecSuccess)
        #expect(SecTrustSetVerifyDate(made, Self.notBefore.addingTimeInterval(3600) as CFDate) == errSecSuccess)
        var error: CFError?
        #expect(SecTrustEvaluateWithError(made, &error), "\(String(describing: error))")

        let wrongHost = SecPolicyCreateSSL(true, "other.local" as CFString)
        #expect(SecTrustSetPolicies(made, wrongHost) == errSecSuccess)
        #expect(!SecTrustEvaluateWithError(made, nil))
    }

    @Test func fingerprintFormat() throws {
        let der = try make()
        let fingerprint = SelfSignedCertificate.fingerprint(der)
        #expect(fingerprint.count == 95)
        let pairs = fingerprint.split(separator: ":")
        #expect(pairs.count == 32)
        #expect(pairs.allSatisfy { $0.count == 2 && $0.allSatisfy { "0123456789ABCDEF".contains($0) } })
        let expected = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
        #expect(fingerprint == expected)
    }
}
