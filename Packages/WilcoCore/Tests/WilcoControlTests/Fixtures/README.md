# Test fixtures

`viewer-test-identity.p12` is a throwaway test key: a P-256 key and a
self-signed certificate (CN "Wilco test", SAN `DNS:localhost`), password
`wilco-test`. Its private key is public in this repository on purpose. It
exists only so `ViewerServerTests` can run the HTTPS server on CI without a
keychain, it is imported memory-only, and it has no use outside the tests.
Nothing trusts it.

Made once with:

    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -sha256 \
      -days 36500 -nodes -subj "/CN=Wilco test" -addext "subjectAltName=DNS:localhost" \
      -keyout key.pem -out cert.pem
    openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Wilco test" \
      -passout pass:wilco-test -out viewer-test-identity.p12
