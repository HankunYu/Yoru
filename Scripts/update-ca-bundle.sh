#!/bin/sh
# Refreshes the bundled CA certificates (Mozilla's, as curl publishes them) that FFmpeg's
# GnuTLS verifies HTTPS against; see "HTTPS from mpv" in Docs/Design.md. Run before a
# release and commit the result.
set -eu
cd "$(dirname "$0")/.."
destination=App/Resources/cacert.pem
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT
curl -fsSL https://curl.se/ca/cacert.pem -o "$temporary/cacert.pem"
curl -fsSL https://curl.se/ca/cacert.pem.sha256 -o "$temporary/cacert.pem.sha256"
(cd "$temporary" && shasum -a 256 -c cacert.pem.sha256 >/dev/null)
mv "$temporary/cacert.pem" "$destination"
echo "$destination: $(grep -c 'BEGIN CERTIFICATE' "$destination") certificates, $(grep -m1 'as of' "$destination" | sed 's/^## *//')"
