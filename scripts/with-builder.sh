#!/usr/bin/env bash
# Run a command with the macOS linux builder VM up, stopping it afterwards if this script started it.
set -euo pipefail

[ "$(uname)" = Darwin ] || exec "$@"

label=org.nixos.nixos-vm-based-linux-builder
qemu='qemu-system-aarch64.*org[.]nixos[.]nixos-vm-based-linux-builder/' # [.] keeps pkill from matching sudo's own argv

if ! pgrep -qf "$qemu"; then
    sudo launchctl kickstart "system/$label"
    trap 'sudo pkill -f "$qemu"' EXIT
    echo "waiting for the linux builder..." >&2
    for _ in $(seq 120); do
        sudo ssh -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
            nixos-vm-based-linux-builder true 2>/dev/null && break
        sleep 1
    done
fi

"$@"
