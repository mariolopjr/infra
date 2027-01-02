[private]
default:
    @just --list

# Apply the config to this machine
rebuild:
    nix run .#write-flake
    {{ if os() == "macos" { "sudo -H darwin-rebuild switch --flake ." } else { "sudo nixos-rebuild switch --flake ." } }}

# Check flake.nix matches the modules' flake-file inputs, then evaluate every host, ISO and package for all systems
check:
    nix build --no-link ".#checks.$(nix eval --raw --impure --expr builtins.currentSystem).check-flake-file"
    @mkdir -p .devenv && printf %s "$PWD" > .devenv/root
    nix flake check --no-build --all-systems --override-input devenv-root "file+file://$PWD/.devenv/root"

# Build every check, host systems included, for this machine's platform. CI builds the others
build:
    @mkdir -p .devenv && printf %s "$PWD" > .devenv/root
    nix flake check --override-input devenv-root "file+file://$PWD/.devenv/root"

fmt:
    nix fmt

# List apps on this Mac that the flake does not manage
drift:
    scripts/drift.sh

# Shellcheck every shell script
lint:
    git ls-files -co --exclude-standard '*.sh' modules/features/claude/hooks/test-region | xargs shellcheck

# Update all inputs or only the named ones
update *inputs:
    nix run .#write-flake
    nix flake update {{ inputs }}
    {{ if inputs == "" { "scripts/update-rex-app.sh" } else { "" } }}

# Build the installer ISO (aarch64 or x86_64)
iso arch="x86_64":
    scripts/with-builder.sh nix build .#packages.{{ arch }}-linux.iso
    ls result/iso

# Build highgarden's SD image and write it to a whole disk: /dev/diskN on macOS, /dev/disk/by-id/usb-...-0:1 on Linux
pi-flash device:
    #!/usr/bin/env bash
    set -euo pipefail
    dev={{ quote(device) }} out={{ quote(device) }}
    if [ "$(uname)" = Darwin ]; then
        [[ $dev =~ ^/dev/disk[0-9]+$ ]] || { echo "want a whole disk like /dev/disk4" >&2; exit 1; }
        diskutil info "$dev" | grep -qE 'Removable Media: +Removable|Device Location: +External' ||
            { echo "$dev is an internal fixed disk, refusing" >&2; exit 1; }
        diskutil list "$dev"
        out=/dev/r${dev#/dev/} # raw device skips the buffer cache, much faster
    else
        lsblk -o NAME,SIZE,RM,MODEL,LABEL "$dev"
    fi
    scripts/with-builder.sh nix build .#nixosConfigurations.highgarden.config.system.build.sdImage
    read -rp "Erase $dev? [y/N] " ok && [ "$ok" = y ]
    if [ "$(uname)" = Darwin ]; then diskutil unmountDisk "$dev"; fi
    # sudo's PATH may pick BSD dd, which lacks conv=fsync
    nix shell --inputs-from . nixpkgs#zstd -c zstdcat result/sd-image/*.img.zst |
        sudo "$(command -v dd)" of="$out" bs=4M conv=fsync status=progress

# Build highgarden here and switch it over SSH (the Pi has no internet)
pi-deploy host="highgarden":
    scripts/with-builder.sh nix run .#nixos-rebuild -- switch --no-reexec --flake .#highgarden --target-host mario@{{ host }} --sudo

# List files on the tmpfs root that may need an entry in preservation.nix
ephemeral:
    scripts/ephemeral.sh

# Check git-ssh-sign recovers the live agent from a stale SSH_AUTH_SOCK
test-git-sign:
    modules/features/git/git-ssh-sign-test.sh

# Check lock-diff lists only the changed root inputs
test-lock-diff:
    modules/features/updates/lock-diff-test.sh

# Check claude-bean and claude-land against scratch repos
test-claude-land:
    modules/features/claude/tests/bean-land-test.sh

# Check the order in which Claude's epic workflow calls its agents, with made-up ones
test-claude-epic:
    nix shell --inputs-from . nixpkgs#nodejs -c node modules/features/claude/tests/epic-test.mjs

# Check the weekly review with made-up sessions and a made-up claude
test-weekly-review:
    python3 modules/features/weekly-review/weekly-review-test.py

# Check the Rex board in a Rex server of its own
test-rex-board:
    modules/features/rex/tests/board-test.sh

# Check tasks: its files, each command, and its lock
test-tasks *sections:
    nix shell --inputs-from . nixpkgs#flock nixpkgs#nushell -c nu modules/features/tasks/tests/tasks-test.nu {{ sections }}

# Check pick-base builds on main or origin/main, whichever is ahead, and refuses diverged history
test-pick-base:
    modules/features/updates/pick-base-test.sh

# Headless check that the Neovim config wires up its plugins and keymaps
test-nvim:
    #!/usr/bin/env bash
    set -euo pipefail
    cfg=$(mktemp -d); trap 'rm -rf "$cfg"' EXIT
    ln -s "$PWD/modules/features/neovim/nvim" "$cfg/nvim"
    for env in SSH_TTY=/dev/pts/0 REX_BLOCK=1; do
        env -u SSH_TTY -u REX_BLOCK "$env" XDG_CONFIG_HOME=$cfg nvim --headless -u "$cfg/nvim/init.lua" -l modules/features/neovim/tests/config_test.lua
    done
