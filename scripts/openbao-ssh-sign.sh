#!/usr/bin/env bash
#
# SSH with short-lived certificates signed by the OpenBao SSH secrets engine.
#
# Reuses the current certificate while it is valid; otherwise logs in to OpenBao
# (if needed), signs the public key for the configured principal, then runs ssh.
# The certificate is written next to the key as <key>-cert.pub (OpenSSH convention).
#
# Configuration file (shell syntax), default ~/.config/openbao-ssh.conf:
#   VAULT_ADDR="https://openbao.example.com"
#   SSH_ROLE="admins"                 # role of the SSH secrets engine
#   SSH_PRINCIPAL="admin"             # principal requested in the certificate
#   SSH_KEY="$HOME/.ssh/id_ed25519"   # private key; the public key is SSH_KEY.pub
#   SSH_MOUNT="ssh"                   # optional, mount path of the SSH secrets engine
#   LOGIN_METHOD="oidc"               # optional, bao login method (oidc, userpass, ...)
#   LOGIN_USERNAME=""                 # optional, for username-based methods
#
# Usage: ./openbao-ssh-sign.sh [ssh arguments...]   e.g. ./openbao-ssh-sign.sh admin@web01

set -euo pipefail

CONFIG="${OPENBAO_SSH_CONFIG:-$HOME/.config/openbao-ssh.conf}"
BAO="${BAO:-bao}"

die() { echo "[ERROR] $*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "usage: $0 [ssh arguments...]"
[[ -f "$CONFIG" ]] || die "configuration file not found: $CONFIG"
# shellcheck source=/dev/null
. "$CONFIG"

: "${VAULT_ADDR:?VAULT_ADDR must be set in $CONFIG}"
: "${SSH_ROLE:?SSH_ROLE must be set in $CONFIG}"
: "${SSH_PRINCIPAL:?SSH_PRINCIPAL must be set in $CONFIG}"
: "${SSH_KEY:?SSH_KEY must be set in $CONFIG}"
SSH_MOUNT="${SSH_MOUNT:-ssh}"
LOGIN_METHOD="${LOGIN_METHOD:-oidc}"
LOGIN_USERNAME="${LOGIN_USERNAME:-}"
export VAULT_ADDR VAULT_CLIENT_TIMEOUT="${VAULT_CLIENT_TIMEOUT:-5}"

CERT="${SSH_KEY}-cert.pub"
[[ -f "$SSH_KEY" && -f "$SSH_KEY.pub" ]] || die "key pair not found: $SSH_KEY(.pub)"

cert_is_valid() {
  # Valid if the certificate exists and does not expire within the next minute.
  [[ -f "$CERT" ]] || return 1
  local valid_to
  valid_to=$(ssh-keygen -L -f "$CERT" | sed -nE 's/^[[:space:]]*Valid: from .* to (.*)$/\1/p')
  [[ -n "$valid_to" && "$valid_to" != "forever" ]] || return 1
  (( $(date -d "$valid_to" +%s) > $(date +%s) + 60 ))
}

openbao_login() {
  "$BAO" token lookup >/dev/null 2>&1 && return 0
  "$BAO" login -method="$LOGIN_METHOD" ${LOGIN_USERNAME:+"username=$LOGIN_USERNAME"} >/dev/null
}

sign_key() {
  local cert
  cert=$("$BAO" write -field=signed_key "$SSH_MOUNT/sign/$SSH_ROLE" \
    public_key=@"$SSH_KEY.pub" valid_principals="$SSH_PRINCIPAL")
  (umask 077 && printf '%s\n' "$cert" > "$CERT")
}

if ! cert_is_valid; then
  openbao_login
  sign_key
fi

exec ssh -o IdentitiesOnly=yes -i "$SSH_KEY" -o CertificateFile="$CERT" "$@"
