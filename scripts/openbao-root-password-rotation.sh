#!/usr/bin/env bash
#
# Rotate root passwords stored in OpenBao and publish their hashes for IaC.
#
# For each host given on the command line:
#   1. generate a new random password;
#   2. keep the current one as root_old_password (rollback);
#   3. write both to   <mount>/servers/<host>/passwords
#   4. write hashes to <mount>/servers/<host>/hashes  (root_sha512, root_yescrypt),
#      ready to be deployed by configuration management (only hashes reach the hosts).
#
# Secrets are passed to the bao CLI as JSON on stdin, never as command-line
# arguments (which would be visible in the process list).
#
# Requirements: bao (or vault) CLI already authenticated, jq, openssl, mkpasswd (whois package)
# Environment:
#   VAULT_ADDR       OpenBao address (required)
#   KV_MOUNT         KV v2 mount path              (default: kv)
#   PASSWORD_LENGTH  length of generated passwords (default: 24)
#   BAO              CLI binary, bao or vault      (default: bao)
#
# Usage: VAULT_ADDR=https://openbao.example.com ./openbao-root-password-rotation.sh web01 db01

set -euo pipefail

KV_MOUNT="${KV_MOUNT:-kv}"
PASSWORD_LENGTH="${PASSWORD_LENGTH:-24}"
BAO="${BAO:-bao}"

die() { echo "[ERROR] $*" >&2; exit 1; }

usage() {
  echo "Usage: VAULT_ADDR=https://openbao.example.com $0 host1 [host2 ...]" >&2
  exit 1
}

generate_password() {
  # Read a bounded amount of random bytes (no SIGPIPE with pipefail) until the length is reached.
  local pw=''
  while (( ${#pw} < PASSWORD_LENGTH )); do
    pw+=$(head -c 64 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9,._#-')
  done
  printf '%s' "${pw:0:PASSWORD_LENGTH}"
}

kv_put_json() {
  # $1: secret path; JSON document on stdin
  "$BAO" kv put -mount="$KV_MOUNT" "$1" - >/dev/null
}

[[ $# -ge 1 ]] || usage
: "${VAULT_ADDR:?VAULT_ADDR must be set}"
for cmd in "$BAO" jq openssl mkpasswd; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
"$BAO" token lookup >/dev/null 2>&1 || die "not authenticated to OpenBao (run: $BAO login)"

for host in "$@"; do
  [[ "$host" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid host name: $host"
  base="servers/$host"

  # An empty value is expected the first time a host is rotated.
  old_pass=$("$BAO" kv get -mount="$KV_MOUNT" -field=root_password "$base/passwords" 2>/dev/null || true)
  new_pass=$(generate_password)

  NEW="$new_pass" OLD="$old_pass" \
    jq -n '{root_password: env.NEW, root_old_password: env.OLD}' \
    | kv_put_json "$base/passwords"

  # Computed first so that a hashing failure stops the script (set -e).
  sha512=$(openssl passwd -6 -stdin <<< "$new_pass")
  yescrypt=$(mkpasswd -m yescrypt --stdin <<< "$new_pass")
  SHA512="$sha512" YESCRYPT="$yescrypt" \
    jq -n '{root_sha512: env.SHA512, root_yescrypt: env.YESCRYPT}' \
    | kv_put_json "$base/hashes"

  echo "[OK] $host"
done

echo "Done. Run your configuration management to deploy the new hashes."
