import CryptoKit
import Foundation
import Security
import Synchronization

/// The certificate and private key the viewer server presents over HTTPS.
///
/// `@unchecked Sendable`: `SecIdentity` is an immutable Core Foundation
/// object that the Security framework lets any thread use; the struct only
/// stores it and never changes it.
public struct ViewerIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    /// The certificate's SHA-256 as uppercase hex pairs, for checking by eye.
    public let fingerprint: String
    /// The one name the certificate is for: `<LocalHostName>.local`.
    public let dnsName: String
}

/// Keeps the viewer's P-256 key and self-signed certificate in the login
/// keychain, and makes them again when the Mac's name changes.
///
/// The identity is never looked up by label: a label query for an identity
/// can return an unrelated one already in the keychain, and using it puts
/// up a password dialog. Instead the key is found by its label and tag, its
/// public key hash (`kSecAttrApplicationLabel`) finds the certificate
/// (`kSecAttrPublicKeyHash`), and the two are checked against each other
/// before they are paired.
public struct ViewerIdentityStore: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        /// The keychain refused to make or store the key or certificate.
        case keychain(OSStatus)
        /// The new key and certificate wouldn't pair into an identity.
        case noIdentity
    }

    let label: String

    public init(label: String = "Wilco viewer") {
        self.label = label
    }

    /// Marks this store's key items, so items with the same label made by
    /// anything else are never picked up.
    var tag: Data { Data("wilco.viewer.key:\(label)".utf8) }

    /// The stored identity if it is whole and its certificate is for
    /// `<localHostName>.local` and still valid; otherwise a new one.
    public func loadOrCreate(localHostName: String) throws -> ViewerIdentity {
        try Self.lock.withLock { _ in
            if let identity = load(dnsName: Self.dnsName(localHostName)) { return identity }
            return try remakeLocked(localHostName: localHostName)
        }
    }

    /// Deletes this store's key and certificate and makes new ones.
    public func remake(localHostName: String) throws -> ViewerIdentity {
        try Self.lock.withLock { _ in try remakeLocked(localHostName: localHostName) }
    }

    /// Deletes this store's keys and the certificates that go with them.
    /// Deleting needs no keychain prompt.
    public func delete() {
        Self.lock.withLock { _ in deleteLocked() }
    }

    /// One keychain change at a time across the process: two loads at once
    /// would each make a key, and the file keychain fails key generation
    /// that runs alongside another.
    private static let lock = Mutex(())

    private func remakeLocked(localHostName: String) throws -> ViewerIdentity {
        deleteLocked()
        return try create(localHostName: localHostName)
    }

    private func deleteLocked() {
        for hash in storedKeyHashes() {
            deleteAll([kSecClass: kSecClassCertificate, kSecAttrPublicKeyHash: hash])
        }
        deleteAll(keyQuery)
    }

    /// Deletes every item matching `query`, a bounded number of times in
    /// case the keychain deletes one match per call.
    private func deleteAll(_ query: [CFString: Any]) {
        var attempts = 0
        while attempts < 64, SecItemDelete(query as CFDictionary) == errSecSuccess { attempts += 1 }
    }

    // MARK: Loading

    static func dnsName(_ localHostName: String) -> String { "\(localHostName).local" }

    /// How long before it expires the certificate is made again (30 days),
    /// so it never runs out mid-show.
    static let renewalMargin: TimeInterval = 30 * 86_400

    private var keyQuery: [CFString: Any] {
        [
            kSecClass: kSecClassKey,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: tag,
            kSecAttrLabel: label,
        ]
    }

    /// The public key hashes (`kSecAttrApplicationLabel`: SHA-1 of the
    /// uncompressed point) of this store's private keys.
    private func storedKeyHashes() -> [Data] {
        var query = keyQuery
        query[kSecMatchLimit] = kSecMatchLimitAll
        query[kSecReturnAttributes] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[CFString: Any]]
        else { return [] }
        return items.compactMap { $0[kSecAttrApplicationLabel] as? Data }
    }

    private func load(dnsName: String) -> ViewerIdentity? {
        let hashes = storedKeyHashes()
        // More than one key means something went wrong; start again.
        guard hashes.count == 1, let hash = hashes.first else { return nil }

        var result: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecAttrPublicKeyHash: hash,
            kSecMatchLimit: kSecMatchLimitAll,
            kSecReturnRef: true,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let certificates = result as? [SecCertificate]
        else { return nil }
        for certificate in certificates {
            guard let key = SecCertificateCopyKey(certificate),
                  let publicKey = Self.publicKeyX963(key),
                  Data(Insecure.SHA1.hash(data: publicKey)) == hash,
                  Self.isUsable(certificate, for: dnsName),
                  let identity = pairedIdentity(for: certificate, publicKey: publicKey)
            else { continue }
            let der = SecCertificateCopyData(certificate) as Data
            return ViewerIdentity(identity: identity, fingerprint: SelfSignedCertificate.fingerprint(der), dnsName: dnsName)
        }
        return nil
    }

    /// The uncompressed public point of a key, or of a private key's public half.
    static func publicKeyX963(_ key: SecKey) -> Data? {
        SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key) ?? key, nil) as Data?
    }

    /// The system's own TLS server check for `dnsName`, with the certificate
    /// as its own anchor, now and a month from now, so a certificate for an
    /// old name or near its end is made again.
    static func isUsable(_ certificate: SecCertificate, for dnsName: String) -> Bool {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, dnsName as CFString), &trust) == errSecSuccess,
              let trust,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil),
              SecTrustSetVerifyDate(trust, Date().addingTimeInterval(renewalMargin) as CFDate) == errSecSuccess
        else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// Pairs the certificate with its private key, and checks the key the
    /// system picked has the certificate's public point. Nothing here signs,
    /// so nothing here can prompt.
    private func pairedIdentity(for certificate: SecCertificate, publicKey: Data) -> SecIdentity? {
        var identity: SecIdentity?
        guard SecIdentityCreateWithCertificate(nil, certificate, &identity) == errSecSuccess, let identity else { return nil }
        var privateKey: SecKey?
        guard SecIdentityCopyPrivateKey(identity, &privateKey) == errSecSuccess, let privateKey,
              Self.publicKeyX963(privateKey) == publicKey
        else { return nil }
        return identity
    }

    // MARK: Making

    private func create(localHostName: String) throws -> ViewerIdentity {
        let dnsName = Self.dnsName(localHostName)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            // Only honoured at the top level: inside kSecPrivateKeyAttrs the
            // file keychain still lets the private key be exported.
            kSecAttrIsExtractable: false,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrLabel: label,
                kSecAttrApplicationTag: tag,
                kSecAttrIsExtractable: false,
            ] as [CFString: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
            throw Failure.keychain(errSecParam)
        }
        do {
            guard let publicKey = Self.publicKeyX963(key) else { throw Failure.noIdentity }
            let der = try SelfSignedCertificate.make(
                commonName: "Wilco on \(localHostName)", dnsName: dnsName, notBefore: Date(),
                serial: Self.randomSerial(), signer: KeychainSigner(key: key, publicKeyX963: publicKey)
            )
            guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { throw Failure.noIdentity }
            let status = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: label] as CFDictionary, nil)
            guard status == errSecSuccess else { throw Failure.keychain(status) }
            guard let identity = pairedIdentity(for: certificate, publicKey: publicKey) else { throw Failure.noIdentity }
            return ViewerIdentity(identity: identity, fingerprint: SelfSignedCertificate.fingerprint(der), dnsName: dnsName)
        } catch {
            deleteLocked()
            throw error
        }
    }

    /// 16 random bytes, top bit clear so the INTEGER is positive, never all zero.
    static func randomSerial() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            bytes = bytes.map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        }
        bytes[0] &= 0x7F
        if bytes.allSatisfy({ $0 == 0 }) { bytes[15] = 1 }
        return Data(bytes)
    }
}

/// Signs with a private key held in the keychain. The first signature after
/// a rebuild of a developer build asks for the login password.
///
/// `@unchecked Sendable`: `SecKey` is an immutable Core Foundation object
/// the Security framework lets any thread sign with.
struct KeychainSigner: CertificateSigner, @unchecked Sendable {
    let key: SecKey
    let publicKeyX963: Data

    func sign(_ message: Data) throws -> Data {
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, nil) else {
            throw ViewerIdentityStore.Failure.keychain(errSecAuthFailed)
        }
        return signature as Data
    }
}
