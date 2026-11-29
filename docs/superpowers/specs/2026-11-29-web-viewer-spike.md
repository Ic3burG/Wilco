# Web viewer spike: certificate and server findings

Date: 2026-11-29. Task 0 of the web viewer plan. The spike code was a
throwaway SwiftPM executable outside the repo; only these findings are kept.

## What was built

A command-line tool (no dependencies, Apple frameworks only) that:

- makes a P-256 key in the login keychain and a self-signed X.509 v3
  certificate with a small hand-written DER encoder;
- finds the identity again on later runs;
- serves `GET /` (a page that opens `EventSource('/stream')` and shows each
  line) and `GET /stream` (SSE, `data: tick N <time>` every second) from an
  `NWListener` with TLS, bound to one interface;
- takes `--port N` (default 8443), `--interface en0` (default: the first
  Wi-Fi or Ethernet interface from `NWPathMonitor`) and `--cleanup`;
- also takes `--p12 file --p12-pass x [--memory-only]` to test an identity
  from a PKCS#12 file.

## Result

It works. The certificate is accepted by `SecCertificateCreateWithData`,
paired with its key, and served over TLS 1.3 (TLS 1.2 also negotiates, TLS 1.1
is refused) by `NWListener` bound to `en0`. `openssl x509 -text` shows the
fields the design asks for, and `security verify-cert -p ssl` accepts it for
`<LocalHostName>.local` when the certificate is given as its own anchor (the
same check a package test with `URLSession` and a pinned anchor would make).

Browser checks from other devices are still to do (see the table at the end).

## APIs used

**Key generation**

```swift
SecKeyCreateRandomKey([
    kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
    kSecAttrKeySizeInBits: 256,
    kSecAttrIsExtractable: false,   // top level; inside kSecPrivateKeyAttrs it is ignored
    kSecPrivateKeyAttrs: [
        kSecAttrIsPermanent: true,
        kSecAttrLabel: "Wilco viewer spike",
        kSecAttrApplicationTag: Data("viewer-spike.key".utf8),
    ],
], &error)
```

No `kSecUseDataProtectionKeychain`, so it lands in the file-based login
keychain. `SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key))` gives
the 65-byte uncompressed point (`04 || X || Y`) for the SubjectPublicKeyInfo.
`SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, tbs)` returns
a DER `ECDSA-Sig-Value` that goes straight into the certificate's signature
BIT STRING.

**Storing the certificate:** `SecItemAdd([kSecClass: kSecClassCertificate,
kSecValueRef: cert, kSecAttrLabel: …])`.

**Correction (found during build):** the spike put `kSecAttrIsExtractable`
inside `kSecPrivateKeyAttrs`, where it is ignored, so the key could be
exported. It must be a top-level key of the request (shown above). Wilco
also finds the identity by public-key hash rather than by label, and deletes
only verified items by reference.

**Identity lookup** (see the gotchas for why it is done this way):

1. `SecItemCopyMatching` for `kSecClassKey`, `kSecAttrKeyClassPrivate`,
   `kSecAttrApplicationTag`, `kSecAttrLabel`, `kSecReturnAttributes` → read
   `kSecAttrApplicationLabel` (the public key's SHA-1 hash).
2. `SecItemCopyMatching` for `kSecClassCertificate` with
   `kSecAttrPublicKeyHash` = that hash.
3. `SecIdentityCreateWithCertificate(nil, cert, &identity)`.

**TLS options**

```swift
let tls = NWProtocolTLS.Options()
sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
params.requiredInterface = interface   // NWInterface from NWPathMonitor.currentPath.availableInterfaces
NWListener(using: params, on: port)
```

The negotiated version is readable on `.ready` from
`sec_protocol_metadata_get_negotiated_tls_protocol_version`.

**Fingerprint:** `SHA256.hash(data: SecCertificateCopyData(cert))` matches
`openssl x509 -fingerprint -sha256`.

## Certificate as served

From `openssl s_client` + `openssl x509 -text`:

- Version 3, random 16-byte positive serial, `ecdsa-with-SHA256`.
- Subject and issuer `CN=Wilco on <LocalHostName>` (UTF8String).
- P-256 (`id-ecPublicKey`, `prime256v1`).
- Basic Constraints critical `CA:FALSE`; Key Usage critical Digital
  Signature; Extended Key Usage TLS Web Server Authentication; SAN
  `DNS:<LocalHostName>.local`; Subject Key Identifier (SHA-1 of the point).
- Validity: not-before an hour back for clock skew, not-after exactly 825 days
  after not-before (UTCTime, as both dates are before 2050).
- Peer signature type `ecdsa_secp256r1_sha256`.

## Keychain prompts (Step 3)

The spike binary is ad-hoc signed by the linker (`Signature=adhoc`), so the
key's access rule names that one build (its CDHash).

| Case | Prompt? |
|---|---|
| First run (creates key and certificate) | No |
| Second run of the same binary | No. Lookup 0.01 s, first signature 0.1–0.2 s |
| Run after a rebuild with a trivial change (CDHash changed) | **Yes.** `SecItemCopyMatching` and `SecIdentityCreateWithCertificate` do not prompt; the first use of the private key does ("viewer-spike wants to sign using key "<key>" in your keychain", asking for the login password, with Always Allow / Deny / Allow). The process blocks until answered. |
| `--cleanup` from a binary not on the key's access list | No. Deleting the key and certificate did not prompt. |

What this means for Wilco:

- The prompt comes on the first **signature**, which is the first TLS
  handshake. The real server should make one throwaway signature with the
  key when sharing is switched on, so any prompt appears while the operator
  is at the Settings page, not when the first viewer connects mid-show.
- Debug and worktree builds will prompt after every rebuild (Always Allow
  only covers that build). Release builds signed the same way each time should
  match across updates; this was not tested here because the spike is
  ad-hoc signed.
- The dialog named the key `"<key>"` even though the key has a label. The real
  key should check what name the dialog shows (perhaps `kSecAttrLabel` on the
  key item is not what the dialog shows) so an operator knows what is asking.
- Any process running as the user can delete the items without a prompt. The
  worst it can do is make every device accept a warning again; no new risk.

## Identity without the login keychain (for package tests)

Tested with a P-256 key and certificate from `openssl req -x509`, exported
with `openssl pkcs12 -export` (both the OpenSSL 3 default encryption and
`-legacy`).

- `SecPKCS12Import(data, [kSecImportExportPassphrase: pw, kSecImportToMemoryOnly: true])`
  gives a `SecIdentity` that `NWListener` serves over TLS 1.3 and that
  signs with no prompt, and **nothing is added to the login keychain**
  (checked with `security find-certificate` before and after). It worked
  from a binary that was not on any key's access list. `kSecImportToMemoryOnly`
  is macOS 15+, which the deployment target already is.
- Without `kSecImportToMemoryOnly`, macOS imports the identity into the
  login keychain (the test item was then deleted by hand).

So package tests can build an identity in memory: generate the key with
`SecKeyCreateRandomKey` **without** `kSecAttrIsPermanent`, build the
certificate with the real encoder, and then either (a) wrap key and
certificate in an in-memory PKCS#12 and import it memory-only, or (b) check a
fixed test PKCS#12 into the test fixtures. (b) is simpler and was proven here;
(a) needs a PKCS#12 encoder, which is more ASN.1 than the plan wants. As far as
I know there is no public macOS API that pairs a non-permanent `SecKey` with
a certificate into a `SecIdentity` (`SecIdentityCreate` is not public); this
was not tested. So a fixture `.p12` with a known password is the
recommended route. Note that a
fixture's private key is public in the repo; it is only ever a test key.

## curl and openssl checks (from this Mac)

- `curl -vk https://<LocalHostName>.local:8443/`: 200, TLSv1.3 /
  AEAD-CHACHA20-POLY1305-SHA256, subject and dates as above.
- `curl -k -N …/stream`: `: hello` comment, then `data: tick N
  2026-11-29T10:42:16Z` once a second.
- `curl -k https://<en0 IPv4>:8443/`: 200.
- `curl` without `-k`: exit 60 (untrusted issuer), as expected.
- `curl -k https://127.0.0.1:8443/`: connection refused (exit 7). The
  listener bound to `en0` does not answer on loopback.
- `.local` resolves first to `::1` and `fe80::1` (loopback, refused), then to
  en0's link-local IPv6, which connected. Server log showed peers as
  `fe80::…%en0`, so the subnet check in the design must allow en0's IPv6
  link-local range as well as its IPv4 subnet, or `.local` visits from this
  Mac (and probably others) will be refused.
- `openssl s_client`: TLSv1.3 `TLS_AES_256_GCM_SHA384`, verify error 18
  (self-signed), as expected. `-tls1_2`: TLSv1.2
  `ECDHE-ECDSA-AES256-GCM-SHA384`. `-tls1_1`: alert protocol version (70);
  server logged `-9836 bad protocol version`.
- `security verify-cert -c cert.pem -r cert.pem -p ssl -s <name>.local`:
  "certificate verification successful". With `-s <IPv4>`: "Host name
  mismatch", as the design expects.

## Gotchas

1. **An identity query by label is not to be trusted.** `SecItemCopyMatching`
   with `kSecClass: kSecClassIdentity, kSecAttrLabel: "Wilco viewer spike"`
   returned success with an **unrelated** identity already in the login
   keychain (an RSA Apple ID identity). The label filter was effectively
   ignored. Serving it failed and, worse, put up a keychain password dialog
   asking to use that other key (dismissed with Deny). Never look the identity
   up by label alone; use the key-tag → public key hash → certificate route
   above, and check the certificate's key matches before use.
2. **The file keychain ignores `kSecAttrLabel` on a certificate add.** The
   certificate's label became its subject CN ("Wilco on <name>"), so a
   certificate query by the spike label found nothing. Find it by
   `kSecAttrPublicKeyHash` instead.
3. **`kSecAttrApplicationLabel` of the private key is SHA-1 of the
   uncompressed public point** and matches the certificate's
   `kSecAttrPublicKeyHash`, so the pair links up with no extra work.
4. **ASN.1:** nothing was rejected. Points to keep: INTEGERs need a leading
   `00` when the top bit is set (serial); Key Usage digitalSignature is BIT
   STRING `03 02 07 80` (7 unused bits); the SAN dNSName is context tag `0x82`
   (implicit IA5String); the version is `[0] EXPLICIT INTEGER 2`; extensions
   are `[3] EXPLICIT SEQUENCE`; the signature algorithm has no NULL
   parameters for ECDSA; dates before 2050 must be UTCTime.
5. **Validity:** keep not-after minus not-before at 825 days or less. The
   first version had 825 days from now plus an hour of back-dating;
   `security verify-cert` with a custom anchor accepted that, but browsers
   may apply Apple's 825-day rule more strictly, so the final certificate
   uses exactly 825 days in total.
6. `NWPathMonitor.availableInterfaces` listed `en0` twice and no `lo0`; dedupe
   by name in the interface picker.
7. A keychain prompt raised by a process stays on screen after that process
   is killed.

## Browser checks (owner)

Server relaunched for the owner with the command in the task report. Visit
`https://<LocalHostName>.local:8443/` and compare the certificate SHA-256
with the one the server prints.

| Browser | Warning shown and accepted | Stream works | Exception survives browser restart | Survives device sleep | Visiting by IP: what warning |
|---|---|---|---|---|---|
| Safari (macOS) | | | | | |
| Safari (iOS/iPadOS) | | | | | |
| Chrome | | | | | |
| Firefox | | | | | |
| Edge | | | | | |
