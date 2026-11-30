#!/usr/bin/env bash
# List apps on this Mac that is not managed by this flake. Prints one per line or exits 1 if an unmanaged app exists.
set -euo pipefail

# Allowed by the script
allow=(
  "CrossOver Preview.app"
)

host=$(scutil --get LocalHostName)
mas_ids=$(nix eval --json ".#darwinConfigurations.$host.config.homebrew.masApps" | jq -r '.[]')

casks=$(cat "$(brew --caskroom)"/*/.metadata/*/*/Casks/*.json "$(brew --caskroom)"/*/.metadata/INSTALL_RECEIPT.json 2>/dev/null)

managed() {
  local app=$1 name id adam
  name=$(basename "$app")
  printf '%s\n' "${allow[@]}" | grep -Fxq -- "$name" && return
  # Steam's per-game launchers
  grep -qs 'steam://run/' "$app"/Contents/MacOS/* && return
  id=$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null || true)
  [[ $id == com.apple.* && ! -d $app/Contents/_MASReceipt ]] && return
  if [ -d "$app/Contents/_MASReceipt" ]; then
    adam=$(mdls -raw -name kMDItemAppStoreAdamID "$app")
    grep -Fxq -- "$adam" <<<"$mas_ids" && return
    echo "$app (App Store $adam, not in homebrew.masApps)"
    return
  fi
  grep -Fq -- "\"$name\"" <<<"$casks" && return
  [ -n "$id" ] && grep -Fq -- "$id" <<<"$casks" && return
  echo "$app"
}

found=0
for app in /Applications/*.app /Applications/Utilities/*.app "$HOME"/Applications/*.app; do
  [ -e "$app" ] || continue
  out=$(managed "$app") || true
  [ -n "$out" ] && echo "$out" && found=1
done
exit $found
