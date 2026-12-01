#!/usr/bin/env bash
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>
# SwiftBar menu over infra-update's results in ~/.cache/infra-update.
state=${XDG_CACHE_HOME:-$HOME/.cache}/infra-update
status=$(cat "$state/status" 2>/dev/null)
count=$(cat "$state/count" 2>/dev/null || echo 0)
casks=$(grep -cs . "$state/casks")
inputs=$(grep -cs . "$state/inputs")
total=$((count + ${casks:-0}))
check="bash=/bin/launchctl param1=kickstart param2=gui/$(id -u)/org.nix-community.home.infra-update terminal=false refresh=true"

case $status in
checking) echo "| sfimage=arrow.triangle.2.circlepath" ;;
error*) echo "| sfimage=exclamationmark.triangle" ;;
*) if ((total > 0)); then echo "$total | sfimage=shippingbox"; else echo "| sfimage=checkmark.circle"; fi ;;
esac
echo ---

case $status in
checking) echo "Checking for updates… | sfimage=arrow.triangle.2.circlepath" ;;
error*) echo "Last check failed | sfimage=exclamationmark.triangle sfcolor=#FF9F0A" ;;
"") echo "Not checked yet" ;;
*) if ((total + ${inputs:-0} > 0)); then echo "$total updates"; else echo "Up to date | sfimage=checkmark.circle"; fi ;;
esac
[[ -n $status ]] && echo "Checked $(/usr/bin/stat -f '%Sm' -t '%a %H:%M' "$state/status") | size=11 color=#8E8E93,#98989D"

# Inputs alone count too: a lock change with no package change here can still reach other hosts.
if [[ $status == ok ]] && ((total + ${inputs:-0} > 0)); then
  ((inputs > 0)) && echo "Inputs ($inputs) | sfimage=link"
  while read -r name old new url; do
    line="--$name  $old → $new | font=Menlo size=12"
    [[ $url != - ]] && line+=" href=$url"
    echo "$line"
  done <"$state/inputs"

  ((count > 0)) && echo "Packages ($count) | sfimage=shippingbox"
  for kind in "U:Updated:arrow.up.circle" "D:Downgraded:arrow.down.circle" "C:Changed:arrow.left.arrow.right.circle" \
    "A:Added:plus.circle" "R:Removed:minus.circle"; do
    IFS=: read -r tag title icon <<<"$kind"
    lines=$(grep "^\[$tag" "$state/diff" | sed -E 's/^\[..\] +#[0-9]+ +//; s/ -> / → /g')
    [[ -n $lines ]] || continue
    echo "--$title ($(grep -c . <<<"$lines")) | sfimage=$icon"
    while read -r l; do echo "----$l | font=Menlo size=12"; done <<<"$lines"
  done
  if ((${casks:-0} > 0)); then
    echo "Casks ($casks) | sfimage=macwindow"
    while read -r name old new; do echo "--$name  $old → $new | font=Menlo size=12"; done <"$state/casks"
  fi
  grep '^Closure size' "$state/diff" | sed -E 's/^Closure size: //; s/^/Closure: /; s/$/ | size=11/'
  echo ---
  echo "Update now… | sfimage=arrow.down.circle bash=@apply@ terminal=true refresh=true"
fi
echo ---
[[ $status == checking ]] || echo "Check now | sfimage=arrow.clockwise $check"
if [[ $status == error* ]]; then echo "Open log | bash=/usr/bin/open param1=$state/log terminal=false"; fi
