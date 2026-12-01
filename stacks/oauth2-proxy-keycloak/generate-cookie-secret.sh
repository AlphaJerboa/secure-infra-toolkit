#!/usr/bin/env bash
# Generate the OAuth2 Proxy cookie secret: 32 random bytes, URL-safe base64
# (format recommended by the oauth2-proxy documentation).
set -euo pipefail
mkdir -p secrets
(umask 077 && head -c 32 /dev/urandom | base64 | tr -d '\n' | tr '+/' '-_' > secrets/cookie_secret)
echo "secrets/cookie_secret created"
