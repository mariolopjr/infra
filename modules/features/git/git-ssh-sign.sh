#!/usr/bin/env bash
# gpg.ssh.program. Callers outside a fresh login shell (Claude, rex sessions started over SSH or
# before a reboot) can carry an empty or stale SSH_AUTH_SOCK, so signing fails or falls back to
# the passphrase key. Swap it for the live agent: launchd's (macOS) or pam_ssh_add's (Linux).
if [ ! -S "${SSH_AUTH_SOCK:-}" ]; then
  for sock in \
    "$(launchctl getenv SSH_AUTH_SOCK 2>/dev/null)" \
    "$(systemctl --user show-environment 2>/dev/null | sed -n 's/^SSH_AUTH_SOCK=//p')" \
    /var/run/com.apple.launchd.*/Listeners /private/tmp/com.apple.launchd.*/Listeners; do
    if [ -S "$sock" ] && [ -O "$sock" ]; then
      export SSH_AUTH_SOCK="$sock"
      break
    fi
  done
fi
exec ssh-keygen "$@"
