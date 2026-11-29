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
///
/// Deleting never trusts a query's filter either: items are fetched, each
/// one is checked to be this store's, and only those are deleted by
/// reference, so a keychain that ignored a filter can't take other items
/// with it.
///
/// Call `loadOrCreate` and `remake` off the main thread: they block on the
/// keychain and on trust evaluation.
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
    /// Throws ``SelfSignedCertificate/Failure/badDNSName``, leaving the
    /// keychain alone, when `<localHostName>.local` isn't a host name.
    public func loadOrCreate(localHostName: String) throws -> ViewerIdentity {
        let dnsName = try Self.checkedDNSName(localHostName)
        return try Self.lock.withLock { _ in
            if let identity = load(dnsName: dnsName) { return identity }
            return try remakeLocked(localHostName: localHostName, dnsName: dnsName)
        }
    }

    /// Deletes this store's key and certificate and makes new ones. Throws
    /// without deleting anything when the name isn't a host name.
    public func remake(localHostName: String) throws -> ViewerIdentity {
        let dnsName = try Self.checkedDNSName(localHostName)
        return try Self.lock.withLock { _ in try remakeLocked(localHostName: localHostName, dnsName: dnsName) }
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

    private func remakeLocked(localHostName: String, dnsName: String) throws -> ViewerIdentity {
        deleteLocked()
        return try create(localHostName: localHostName, dnsName: dnsName)
    }

    /// Deletes, one by one and by reference, the certificates whose public
    /// key is one of this store's keys, then those keys.
    private func deleteLocked() {
        let keys = storedKeys()
        for key in keys {
            for certificate in certificates(publicKeyHash: key.hash) {
                SecItemDelete([kSecClass: kSecClassCertificate, kSecValueRef: certificate] as CFDictionary)
            }
        }
        for key in keys {
            SecItemDelete([kSecClass: kSecClassKey, kSecValueRef: key.reference] as CFDictionary)
        }
    }

    // MARK: Loading

    /// `<localHostName>.local` in lower case, or `badDNSName`.
    static func checkedDNSName(_ localHostName: String) throws -> String {
        let name = "\(localHostName).local".lowercased()
        guard SelfSignedCertificate.isValidDNSName(name) else { throw SelfSignedCertificate.Failure.badDNSName }
        return name
    }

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

    private struct StoredKey {
        /// The keychain item, used only to delete it.
        var reference: Any
        /// `kSecAttrApplicationLabel`: SHA-1 of the uncompressed public point.
        var hash: Data
    }

    /// This store's private keys: the query asks for its label and tag, and
    /// each result is checked for them again in case a filter was ignored.
    private func storedKeys() -> [StoredKey] {
        var query = keyQuery
        query[kSecMatchLimit] = kSecMatchLimitAll
        query[kSecReturnAttributes] = true
        query[kSecReturnRef] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[CFString: Any]]
        else { return [] }
        return items.compactMap { item in
            guard item[kSecAttrLabel] as? String == label,
                  item[kSecAttrApplicationTag] as? Data == tag,
                  item[kSecAttrKeyClass] as? String == kSecAttrKeyClassPrivate as String,
                  let hash = item[kSecAttrApplicationLabel] as? Data, hash.count == 20,
                  let reference = item[kSecValueRef]
            else { return nil }
            return StoredKey(reference: reference, hash: hash)
        }
    }

    /// Certificates whose public point hashes to `publicKeyHash`, checked
    /// one by one rather than trusting the query.
    private func certificates(publicKeyHash: Data) -> [SecCertificate] {
        var result: CFTypeRef?
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecAttrPublicKeyHash: publicKeyHash,
            kSecMatchLimit: kSecMatchLimitAll,
            kSecReturnRef: true,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let certificates = result as? [SecCertificate]
        else { return [] }
        return certificates.filter { certificate in
            guard let key = SecCertificateCopyKey(certificate), let point = Self.publicKeyX963(key) else { return false }
            return Data(Insecure.SHA1.hash(data: point)) == publicKeyHash
        }
    }

    private func load(dnsName: String) -> ViewerIdentity? {
        let keys = storedKeys()
        // More than one key means something went wrong; start again.
        guard keys.count == 1, let hash = keys.first?.hash else { return nil }
        for certificate in certificates(publicKeyHash: hash) {
            guard let key = SecCertificateCopyKey(certificate),
                  let publicKey = Self.publicKeyX963(key),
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

    private func create(localHostName: String, dnsName: String) throws -> ViewerIdentity {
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
