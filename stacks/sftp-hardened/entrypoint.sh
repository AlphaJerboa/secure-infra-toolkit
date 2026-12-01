#!/bin/sh
set -e

# Set up permissions for bind mounted volume
mkdir -p /data
chown root:root /data
chmod 755 /data
mkdir -p /data/upload
chown -R sshfsuser:sshfsgroup /data/upload
chmod 755 /data/upload

# Generate missing host keys only (ssh-keygen -A never overwrites existing keys)
ssh-keygen -A

# Start SSH server in the foreground, logs to stderr.
# (No -d: debug mode serves a single connection and then exits.)
exec /usr/sbin/sshd -D -e -f /etc/ssh/sshd_config

