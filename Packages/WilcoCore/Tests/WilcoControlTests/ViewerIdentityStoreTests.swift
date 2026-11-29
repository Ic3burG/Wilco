import CryptoKit
import Foundation
import Security
import Testing
@testable import WilcoControl

/// These add a key and a certificate to the login keychain and delete them
/// again, so they only run with `WILCO_KEYCHAIN_TESTS=1`. Each test has its
/// own label and host name and never touches items it didn't make.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WILCO_KEYCHAIN_TESTS"] == "1"))
struct ViewerIdentityStoreTests {
    let store = ViewerIdentityStore(label: "Wilco viewer test \(UUID().uuidString)")
    let host = "wilco-test-\(UUID().uuidString.prefix(8).lowercased())"

    private func certificate(_ identity: ViewerIdentity) throws -> SecCertificate {
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(identity.identity, &certificate) == errSecSuccess)
        return try #require(certificate)
    }

    /// The system's TLS server check for `name`, with the certificate as its own anchor.
    private func trusted(_ certificate: SecCertificate, for name: String) -> Bool {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, name as CFString), &trust) == errSecSuccess,
              let trust
        else { return false }
        SecTrustSetAnchorCertificates(trust, [certificate] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        SecTrustSetNetworkFetchAllowed(trust, false)
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// SHA-1 of the certificate's public point, which is how the keychain
    /// links the certificate (`kSecAttrPublicKeyHash`) to its key
    /// (`kSecAttrApplicationLabel`). Works after the items are deleted.
    private func publicKeyHash(_ identity: ViewerIdentity) throws -> Data {
        let key = try #require(SecCertificateCopyKey(try certificate(identity)))
        let point = try #require(SecKeyCopyExternalRepresentation(key, nil) as Data?)
        return Data(Insecure.SHA1.hash(data: point))
    }

    private func count(_ query: [CFString: Any]) -> Int {
        var query = query
        query[kSecMatchLimit] = kSecMatchLimitAll
        query[kSecReturnAttributes] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return 0 }
        return (result as? [Any])?.count ?? 0
    }

    @Test func createsThenLoadsSameIdentity() throws {
        defer { store.delete() }
        let first = try store.loadOrCreate(localHostName: host)
        let second = try store.loadOrCreate(localHostName: host)
        #expect(first.fingerprint == second.fingerprint)
        #expect(first.dnsName == "\(host).local")
        #expect(first.fingerprint == SelfSignedCertificate.fingerprint(SecCertificateCopyData(try certificate(second)) as Data))
        #expect(trusted(try certificate(second), for: "\(host).local"))
    }

    @Test func remakesWhenNameChanges() throws {
        defer { store.delete() }
        let first = try store.loadOrCreate(localHostName: host)
        let other = "\(host)-other"
        let second = try store.loadOrCreate(localHostName: other)
        #expect(first.fingerprint != second.fingerprint)
        #expect(second.dnsName == "\(other).local")
        #expect(trusted(try certificate(second), for: "\(other).local"))
        #expect(!trusted(try certificate(second), for: "\(host).local"))
        // The old certificate went with the old key.
        #expect(count([kSecClass: kSecClassCertificate, kSecAttrPublicKeyHash: try publicKeyHash(first)]) == 0)
    }

    @Test func remakeReplaces() throws {
        defer { store.delete() }
        let first = try store.loadOrCreate(localHostName: host)
        let second = try store.remake(localHostName: host)
        #expect(first.fingerprint != second.fingerprint)
        let third = try store.loadOrCreate(localHostName: host)
        #expect(third.fingerprint == second.fingerprint)
        #expect(count([kSecClass: kSecClassCertificate, kSecAttrPublicKeyHash: try publicKeyHash(first)]) == 0)
        #expect(count([kSecClass: kSecClassKey, kSecAttrLabel: store.label]) == 1)
    }

    @Test func deleteRemovesEverything() throws {
        defer { store.delete() }
        let identity = try store.loadOrCreate(localHostName: host)
        let hash = try publicKeyHash(identity)
        #expect(count([kSecClass: kSecClassKey, kSecAttrLabel: store.label]) >= 1)
        #expect(count([kSecClass: kSecClassCertificate, kSecAttrPublicKeyHash: hash]) == 1)
        store.delete()
        #expect(count([kSecClass: kSecClassKey, kSecAttrLabel: store.label]) == 0)
        #expect(count([kSecClass: kSecClassCertificate, kSecAttrPublicKeyHash: hash]) == 0)
        #expect(count([kSecClass: kSecClassCertificate, kSecAttrLabel: "Wilco on \(host)"]) == 0)
    }

    /// The identity can sign, and its key is the certificate's key.
    @Test func identitySignsWithCertificateKey() throws {
        defer { store.delete() }
        let identity = try store.loadOrCreate(localHostName: host)
        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(identity.identity, &key) == errSecSuccess)
        let privateKey = try #require(key)
        let message = Data("hello".utf8)
        let signature = try #require(SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, message as CFData, nil))
        let publicKey = try #require(SecCertificateCopyKey(try certificate(identity)))
        #expect(SecKeyVerifySignature(publicKey, .ecdsaSignatureMessageX962SHA256, message as CFData, signature, nil))
    }

    /// The private key never leaves the keychain, even for this process.
    @Test func privateKeyCannotBeExported() throws {
        defer { store.delete() }
        let identity = try store.loadOrCreate(localHostName: host)
        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(identity.identity, &key) == errSecSuccess)
        let privateKey = try #require(key)
        #expect(SecKeyCopyExternalRepresentation(privateKey, nil) == nil)
    }
}
