import CryptoKit
import Foundation

/// Holds a P-256 private key and signs with it. The key itself stays with
/// the signer (for the app, in the keychain).
public protocol CertificateSigner: Sendable {
    /// The public key as an uncompressed point: `04 || X || Y`, 65 bytes.
    var publicKeyX963: Data { get }
    /// A DER `ECDSA-Sig-Value` over the SHA-256 hash of `message`.
    func sign(_ message: Data) throws -> Data
}

/// Builds the X.509 v3 certificate the viewer server presents over HTTPS:
/// self-signed, P-256 with ECDSA-SHA256, for one host name, usable only as a
/// TLS server certificate.
public struct SelfSignedCertificate {
    public enum Failure: Error, Equatable, Sendable {
        /// Empty, too long, or containing control characters.
        case badCommonName
        /// Not a host name made of letters, digits, hyphens and dots.
        case badDNSName
        /// Fewer than one day, or more than ``maxDays``.
        case badDays
        /// Empty, zero, or longer than the 20 bytes RFC 5280 allows.
        case badSerial
        /// The validity would fall outside the years 1–9999.
        case badDate
        /// The signer's public key isn't an uncompressed point on P-256.
        case badPublicKey
        /// The signer returned something that isn't a DER signature.
        case badSignature
        /// The signature doesn't verify with the signer's own public key.
        case signerMismatch
    }

    /// macOS refuses a TLS server certificate valid for longer than 825 days
    /// in all, even one the user has chosen to trust.
    public static let maxDays = 825
    static let day: TimeInterval = 86_400

    /// The certificate in DER. Its validity starts one day before `notBefore`
    /// (for clocks that run behind) and lasts `days` days in all, that day
    /// included, so it ends `days - 1` days after `notBefore`.
    public static func make(
        commonName: String, dnsName: String, notBefore: Date, days: Int = 825,
        serial: Data, signer: CertificateSigner
    ) throws -> Data {
        guard isValidCommonName(commonName) else { throw Failure.badCommonName }
        guard isValidDNSName(dnsName) else { throw Failure.badDNSName }
        guard (1...maxDays).contains(days) else { throw Failure.badDays }
        guard (1...20).contains(serial.count), serial.contains(where: { $0 != 0 }) else { throw Failure.badSerial }
        let publicKey = signer.publicKeyX963
        guard publicKey.count == 65, publicKey.first == 0x04,
              let verifier = try? P256.Signing.PublicKey(x963Representation: publicKey)
        else { throw Failure.badPublicKey }

        let start = notBefore.addingTimeInterval(-day)
        let end = start.addingTimeInterval(TimeInterval(days) * day)
        guard start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite,
              (1...9999).contains(DER.utcYear(start)), (1...9999).contains(DER.utcYear(end))
        else { throw Failure.badDate }

        let name = DER.sequence([
            DER.set([DER.sequence([DER.oid(OID.commonName), DER.utf8String(commonName)])]),
        ])
        let tbs = DER.sequence([
            DER.contextSpecific(tag: 0, constructed: true, DER.integer(UInt(2))),  // v3
            DER.integer(serial),
            signatureAlgorithm,
            name,  // issuer
            DER.sequence([DER.time(start), DER.time(end)]),
            name,  // subject
            DER.sequence([
                DER.sequence([DER.oid(OID.ecPublicKey), DER.oid(OID.prime256v1)]),
                DER.bitString(publicKey),
            ]),
            DER.contextSpecific(tag: 3, constructed: true, DER.sequence(extensions(dnsName: dnsName))),
        ])

        let signature = try signer.sign(tbs)
        guard signature.count >= 8, signature.first == DER.sequenceTag,
              let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature)
        else { throw Failure.badSignature }
        // A signer whose key doesn't match what it reports would make a
        // certificate no client can verify.
        guard verifier.isValidSignature(parsed, for: tbs) else { throw Failure.signerMismatch }
        return DER.sequence([tbs, signatureAlgorithm, DER.bitString(signature)])
    }

    /// The SHA-256 of the DER as uppercase hex pairs joined by colons, the
    /// way browsers and `openssl x509 -fingerprint -sha256` show it.
    public static func fingerprint(_ der: Data) -> String {
        let digits = Array("0123456789ABCDEF")
        return SHA256.hash(data: der)
            .map { String([digits[Int($0 >> 4)], digits[Int($0 & 0x0F)]]) }
            .joined(separator: ":")
    }

    // MARK: Contents

    enum OID {
        static let commonName: [UInt] = [2, 5, 4, 3]
        static let ecPublicKey: [UInt] = [1, 2, 840, 10045, 2, 1]
        static let prime256v1: [UInt] = [1, 2, 840, 10045, 3, 1, 7]
        static let ecdsaWithSHA256: [UInt] = [1, 2, 840, 10045, 4, 3, 2]
        static let basicConstraints: [UInt] = [2, 5, 29, 19]
        static let keyUsage: [UInt] = [2, 5, 29, 15]
        static let extKeyUsage: [UInt] = [2, 5, 29, 37]
        static let subjectAltName: [UInt] = [2, 5, 29, 17]
        static let serverAuth: [UInt] = [1, 3, 6, 1, 5, 5, 7, 3, 1]
    }

    /// ecdsa-with-SHA256. ECDSA algorithm identifiers have no parameters, not even NULL.
    static let signatureAlgorithm = DER.sequence([DER.oid(OID.ecdsaWithSHA256)])

    static func extensions(dnsName: String) -> [Data] {
        [
            // CA:FALSE is the default, so the BasicConstraints sequence is empty.
            makeExtension(OID.basicConstraints, critical: true, DER.sequence([])),
            // digitalSignature is bit 0: one byte 0x80 with 7 unused bits.
            makeExtension(OID.keyUsage, critical: true, DER.bitString(Data([0x80]), unusedBits: 7)),
            makeExtension(OID.extKeyUsage, critical: false, DER.sequence([DER.oid(OID.serverAuth)])),
            // dNSName is [2] IMPLICIT IA5String.
            makeExtension(OID.subjectAltName, critical: false, DER.sequence([
                DER.contextSpecific(tag: 2, constructed: false, Data(dnsName.utf8)),
            ])),
        ]
    }

    static func makeExtension(_ oid: [UInt], critical: Bool, _ value: Data) -> Data {
        var parts = [DER.oid(oid)]
        if critical { parts.append(DER.boolean(true)) }  // FALSE is the default and DER leaves it out
        parts.append(DER.octetString(value))
        return DER.sequence(parts)
    }

    // MARK: Validation

    static func isValidCommonName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 256
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    /// Letters, digits and hyphens in dot-separated labels of 1–63
    /// characters, 253 characters in all.
    static func isValidDNSName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 253 else { return false }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count)
                && label.utf8.allSatisfy { byte in
                    (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
                        || (0x61...0x7A).contains(byte) || byte == 0x2D
                }
        }
    }
}
