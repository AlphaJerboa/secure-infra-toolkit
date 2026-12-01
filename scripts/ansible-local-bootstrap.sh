#!/usr/bin/env bash
#
# Bootstrap a workstation: install Ansible, fetch a (private) playbook repository
# and run it against the local machine ("reverse Ansible": the target pulls its
# own configuration).
#
# The access token is never written to disk, to the script or to the git remote:
# it comes from GIT_TOKEN or is prompted, and is passed to git as an HTTP header
# through environment variables (not visible in the process list).
#
# Environment:
#   REPO_URL     repository, without scheme (required), e.g. github.com/you/workstation-ansible.git
#   REPO_BRANCH  branch to use               (default: main)
#   PLAYBOOK     playbook to run             (default: main.yml)
#   GIT_TOKEN    token for a private repository (prompted if unset; empty = public repository)
#
# Usage:
#   REPO_URL=github.com/you/workstation-ansible.git ./ansible-local-bootstrap.sh [tag]
#   curl -fsSL https://raw.githubusercontent.com/AlphaJerboa/secure-infra-toolkit/main/scripts/ansible-local-bootstrap.sh \
#     | REPO_URL=github.com/you/workstation-ansible.git bash -s -- development

set -euo pipefail

: "${REPO_URL:?REPO_URL must be set, e.g. github.com/you/workstation-ansible.git}"
REPO_BRANCH="${REPO_BRANCH:-main}"
PLAYBOOK="${PLAYBOOK:-main.yml}"
TAGS="common,${1:-setup}"

die() { echo "[ERROR] $*" >&2; exit 1; }

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

echo "Installing git and Ansible (sudo password may be requested)..."
sudo apt-get update -qq
sudo apt-get install -y -qq git ansible-core

if [[ -z "${GIT_TOKEN+set}" && -r /dev/tty ]]; then
  # stdin may be the script itself (curl | bash): read from the terminal.
  read -rsp "Git token (leave empty for a public repository): " GIT_TOKEN < /dev/tty
  echo
fi

clone_args=(clone --quiet --depth=1 --branch "$REPO_BRANCH" "https://$REPO_URL" "$WORK_DIR/repo")
if [[ -n "${GIT_TOKEN:-}" ]]; then
  auth=$(printf 'x-access-token:%s' "$GIT_TOKEN" | base64 -w0)
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraHeader \
  GIT_CONFIG_VALUE_0="Authorization: Basic $auth" \
    git "${clone_args[@]}" || die "unable to clone $REPO_URL"
  unset auth GIT_TOKEN
else
  git "${clone_args[@]}" || die "unable to clone $REPO_URL"
fi

cd "$WORK_DIR/repo"
ansible-playbook --connection=local --inventory localhost, \
  --tags "$TAGS" --ask-become-pass "$PLAYBOOK"
