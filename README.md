# secure-infra-toolkit

[![lint](https://github.com/AlphaJerboa/secure-infra-toolkit/actions/workflows/lint.yml/badge.svg)](https://github.com/AlphaJerboa/secure-infra-toolkit/actions/workflows/lint.yml)

Small, hardened building blocks for self-hosted infrastructure: secrets with OpenBao, short-lived SSH certificates, ACME automation, SSO in front of legacy applications. Each item comes with an article explaining the design on [alphajerboa.github.io](https://alphajerboa.github.io).

## Scripts

| Script | What it does | Article |
|---|---|---|
| [`openbao-root-password-rotation.sh`](scripts/openbao-root-password-rotation.sh) | Rotates root passwords in OpenBao and publishes SHA-512 / yescrypt hashes for configuration management | [Root password rotation](https://alphajerboa.github.io/security/automation/2025/11/07/automated-root-password-rotation-openbao-ansible.html) |
| [`lego-certificates-to-openbao.sh`](scripts/lego-certificates-to-openbao.sh) | Issues / renews ACME certificates (DNS-01, lego) and stores account, credentials and certificates in OpenBao | [Certificates in OpenBao](https://alphajerboa.github.io/security/automation/2024/10/09/certificate-management-openbao-ansible.html) |
| [`openbao-ssh-sign.sh`](scripts/openbao-ssh-sign.sh) | SSH with short-lived certificates signed by the OpenBao SSH secrets engine | — |
| [`ansible-local-bootstrap.sh`](scripts/ansible-local-bootstrap.sh) | Installs Ansible and applies a (private) playbook repository to the local machine; token never stored | [Reverse Ansible](https://alphajerboa.github.io/automation/gitops/2025/09/25/reverse-ansible-script.html) |

Common design rules: `set -euo pipefail`, no secret on the command line (JSON on stdin), nothing persisted outside OpenBao, input validation, explicit requirements.

## Stacks (Docker Compose)

| Stack | What it does | Article |
|---|---|---|
| [`oauth2-proxy-keycloak`](stacks/oauth2-proxy-keycloak) | Nginx + OAuth2 Proxy + Keycloak (OIDC, PKCE) in front of an application without SSO support; read-only containers, dropped capabilities, internal networks | [SSO for legacy apps](https://alphajerboa.github.io/security/2026/04/22/sso-for-legacy-app.html) |
| [`semaphore-vault-agent`](stacks/semaphore-vault-agent) | Semaphore UI with secrets delegated to OpenBao/Vault through a Vault Agent sidecar (AppRole) | [Semaphore and Vault Agent](https://alphajerboa.github.io/cloud/automation/2026/04/23/semaphore-and-vault-agent.html) |
| [`sftp-hardened`](stacks/sftp-hardened) | SFTP-only OpenSSH server: key-only authentication, chroot, no shell or forwarding | — |
| [`xfce-desktop`](stacks/xfce-desktop) | Disposable XFCE desktop in a container, reachable through noVNC | [XFCE desktop container](https://alphajerboa.github.io/security/container/ia/2025/09/03/xfce-desktop-container.html) |

## Conventions

- Examples use documentation names and addresses only (`example.com`, `192.0.2.0/24`).
- Secrets and certificates are never committed (see `.gitignore`); each stack documents how to create them.
- CI: ShellCheck, Hadolint and `docker compose config` on every push.

## License

MIT — see [LICENSE](LICENSE).
