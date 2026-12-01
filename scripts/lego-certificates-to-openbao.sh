#!/usr/bin/env bash
#
# Obtain or renew ACME certificates with lego (DNS-01) and store them in OpenBao.
#
# OpenBao is the source of truth: the ACME account, the DNS provider credentials
# and the certificates live in the KV store; nothing persists on the machine that
# runs the script (everything happens in a temporary directory removed on exit).
#
# KV layout (KV v2, mount $KV_MOUNT):
#   services/lego          account_json, private_key      ACME account (created on first run)
#   $DNS_SECRET_PATH       one field per environment variable expected by the lego
#                          DNS provider, e.g. GANDIV5_PERSONAL_ACCESS_TOKEN
#   services/<main name>   public_key, private_key        base64-encoded PEM certificate and key
#
# Domains file: one certificate per line, comma-separated names, first name = main name.
#   www.example.com,example.com
#   *.internal.example.com
#
# Requirements: bao (or vault) CLI already authenticated, jq, openssl, lego (v4)
# Environment:
#   VAULT_ADDR        OpenBao address (required)
#   ACME_EMAIL        ACME account e-mail (required)
#   LEGO_DNS          lego DNS provider       (default: gandiv5)
#   DNS_SECRET_PATH   KV path of provider credentials (default: cloud/dns-provider)
#   DOMAINS_FILE      domains list            (default: ./domains.lst)
#   ACME_SERVER       ACME directory URL      (default: Let's Encrypt production)
#   RENEW_DAYS        renew when the certificate expires within N days (default: 30)
#   KV_MOUNT          KV v2 mount path        (default: kv)
#   BAO               CLI binary              (default: bao)

set -euo pipefail

: "${VAULT_ADDR:?VAULT_ADDR must be set}"
: "${ACME_EMAIL:?ACME_EMAIL must be set}"
LEGO_DNS="${LEGO_DNS:-gandiv5}"
DNS_SECRET_PATH="${DNS_SECRET_PATH:-cloud/dns-provider}"
DOMAINS_FILE="${DOMAINS_FILE:-./domains.lst}"
ACME_SERVER="${ACME_SERVER:-https://acme-v02.api.letsencrypt.org/directory}"
RENEW_DAYS="${RENEW_DAYS:-30}"
KV_MOUNT="${KV_MOUNT:-kv}"
BAO="${BAO:-bao}"

die() { echo "[ERROR] $*" >&2; exit 1; }

for cmd in "$BAO" jq lego openssl base64; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
[[ -f "$DOMAINS_FILE" ]] || die "domains file not found: $DOMAINS_FILE"
"$BAO" token lookup >/dev/null 2>&1 || die "not authenticated to OpenBao (run: $BAO login)"

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT
chmod 700 "$WORK_DIR"
umask 077

# lego stores its account under accounts/<ACME server host>/<email>/
SERVER_HOST=$(sed -E 's#^https?://([^/:]+).*#\1#' <<< "$ACME_SERVER")
ACCOUNT_DIR="$WORK_DIR/accounts/$SERVER_HOST/$ACME_EMAIL"
CERT_DIR="$WORK_DIR/certificates"
mkdir -p "$ACCOUNT_DIR/keys" "$CERT_DIR"

kv_field() {
  # $1: path, $2: field — prints the value, or nothing if absent
  "$BAO" kv get -mount="$KV_MOUNT" -field="$2" "$1" 2>/dev/null || true
}

kv_put_json() {
  # $1: path; JSON document on stdin (keeps secrets out of the process list)
  "$BAO" kv put -mount="$KV_MOUNT" "$1" - >/dev/null
}

load_account() {
  local account key
  account=$(kv_field services/lego account_json)
  key=$(kv_field services/lego private_key)
  [[ -n "$account" && -n "$key" ]] || return 1
  printf '%s\n' "$account" > "$ACCOUNT_DIR/account.json"
  printf '%s\n' "$key" > "$ACCOUNT_DIR/keys/$ACME_EMAIL.key"
}

save_account() {
  ACCOUNT="$(cat "$ACCOUNT_DIR/account.json")" KEY="$(cat "$ACCOUNT_DIR/keys/$ACME_EMAIL.key")" \
    jq -n '{account_json: env.ACCOUNT, private_key: env.KEY}' | kv_put_json services/lego
}

export_dns_credentials() {
  # Export every field of the provider secret as an environment variable for lego.
  local json name value
  json=$("$BAO" kv get -mount="$KV_MOUNT" -format=json "$DNS_SECRET_PATH") \
    || die "unable to read DNS provider credentials at $DNS_SECRET_PATH"
  while IFS= read -r name; do
    [[ "$name" =~ ^[A-Z_][A-Z0-9_]*$ ]] || die "invalid variable name in $DNS_SECRET_PATH: $name"
    value=$(jq -r --arg n "$name" '.data.data[$n]' <<< "$json")
    export "$name=$value"
  done < <(jq -r '.data.data | keys[]' <<< "$json")
}

lego_cmd() {
  lego --server "$ACME_SERVER" --email "$ACME_EMAIL" --accept-tos \
       --path "$WORK_DIR" --key-type ec256 --dns "$LEGO_DNS" "$@"
}

cert_file_name() {
  # lego replaces '*' by '_' in file names (wildcards)
  printf '%s' "${1//\*/_}"
}

needs_issuance() {
  # $1: main name — true if the certificate is absent from OpenBao or expires within RENEW_DAYS.
  # (lego's own "renew" command needs metadata files that are not kept in OpenBao.)
  local crt
  crt=$(kv_field "services/$1" public_key)
  [[ -n "$crt" ]] || return 0
  ! base64 -d <<< "$crt" | openssl x509 -noout -checkend $(( RENEW_DAYS * 86400 )) >/dev/null
}

upload_certificate() {
  local file
  file=$(cert_file_name "$1")
  CRT="$(base64 -w0 < "$CERT_DIR/$file.crt")" KEY="$(base64 -w0 < "$CERT_DIR/$file.key")" \
    jq -n '{public_key: env.CRT, private_key: env.KEY}' | kv_put_json "services/$1"
}

account_existed=true
load_account || account_existed=false
export_dns_credentials

while IFS= read -r line; do
  line="${line//[[:space:]]/}"
  [[ -z "$line" || "$line" == \#* ]] && continue
  main="${line%%,*}"
  domain_args=()
  IFS=',' read -ra names <<< "$line"
  for name in "${names[@]}"; do domain_args+=(--domains "$name"); done

  if ! needs_issuance "$main"; then
    echo "[SKIP] $main: valid for more than $RENEW_DAYS days"
    continue
  fi
  lego_cmd "${domain_args[@]}" run >/dev/null || die "issuance failed for $main"
  upload_certificate "$main"
  echo "[ISSUED] $main"
done < "$DOMAINS_FILE"

if [[ "$account_existed" == false && -f "$ACCOUNT_DIR/account.json" ]]; then
  save_account
  echo "[OK] ACME account stored in OpenBao (services/lego)"
fi
