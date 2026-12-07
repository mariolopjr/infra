#!/usr/bin/env bash
# <xbar.title>Infra Updater</xbar.title>
# <xbar.version>@rev@</xbar.version>
# <xbar.desc>Builds ~/.config/infra caught up with origin plus fresh flake inputs, and lists the commit, input, package and cask changes. Update commits, switches, then pushes.</xbar.desc>
# <xbar.author>mario</xbar.author>
# <xbar.author.github>mariolopjr</xbar.author.github>
# <xbar.abouturl>https://github.com/mariolopjr/infra/tree/main/modules/features/updates</xbar.abouturl>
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
commits=$(grep -cs . "$state/commits")
total=$((count + ${casks:-0}))
muted="size=11 color=#6e6e73,#98989d"
mono="font=Menlo size=12"
open="bash=/usr/bin/open terminal=false param1"
check="bash=/bin/launchctl param1=kickstart param2=gui/$(id -u)/org.nix-community.home.infra-update terminal=false refresh=true"
# Inputs and commits alone count too: they can change other hosts without changing this one.
pending=$([[ $status == ok ]] && ((total + ${inputs:-0} + ${commits:-0} > 0)) && echo 1)

case $status in
checking) echo "| sfimage=arrow.triangle.2.circlepath sfsize=14" ;;
updating) echo "| sfimage=terminal sfsize=14" ;;
error*) echo "| sfimage=exclamationmark.triangle.fill sfcolor=#ff9f0a sfsize=14" ;;
*) if [[ $pending ]]; then echo "$total | sfimage=shippingbox.fill sfsize=14"; else echo "| sfimage=shippingbox sfsize=14"; fi ;;
esac
echo ---

case $status in
checking) echo "Checking for updates… | sfimage=arrow.triangle.2.circlepath" ;;
updating) echo "Updating in Terminal… | sfimage=terminal" ;;
error*) echo "Last check failed | sfimage=exclamationmark.triangle.fill sfcolor=#ff9f0a" ;;
"") echo "Not checked yet" ;;
*) if [[ $pending ]]; then echo "$total updates ready | sfimage=shippingbox.fill sfcolor=#0a84ff"; else echo "Up to date | sfimage=checkmark.circle"; fi ;;
esac
if [[ -n $status ]]; then
  closure=$(sed -nE 's/^Closure size: ([0-9]+) -> ([0-9]+) \(([0-9]+) paths added, ([0-9]+) paths removed, delta [^,]*, disk usage ([^)]*)\)\.$/\1 → \2 paths · +\3 −\4 · \5/p' "$state/diff" 2>/dev/null)
  echo "Checked $(/usr/bin/stat -f '%Sm' -t '%a %H:%M' "$state/status")${closure:+ · ${closure##* · }} | $muted"
fi
echo ---

[[ $pending ]] && echo "Update now… | sfimage=arrow.down.circle bash=@term@ param1=Update param2=@apply@ terminal=false refresh=true shortcut=CMD+OPTION+U"
if [[ $status != checking && $status != updating ]]; then
  echo "Check now | sfimage=arrow.clockwise $check"
  # Opens at the end; F follows new lines. Not +F: it left less stuck on "Waiting for data" in a Rex tab
  echo "Open check log | sfimage=doc.text alternate=true bash=@term@ param1=Log param2=/usr/bin/less param3=-R param4=+G param5=$state/log terminal=false"
fi

if [[ $pending ]]; then
  echo ---
  if ((commits > 0)); then
    echo "Commits | sfimage=arrow.triangle.branch badge=$commits"
    while read -r dir sha subject; do
      # Unpushed commits have no GitHub page yet
      if [[ $dir == ↓ ]]; then
        link="tooltip=\"From origin/main\" href=https://github.com/mariolopjr/infra/commit/$sha"
      else
        link='tooltip="Local, pushed by Update"'
      fi
      echo "--$dir $sha  ${subject//|/¦} | $mono length=70 $link"
    done <"$state/commits"
  fi
  if ((inputs > 0)); then
    echo "Inputs | sfimage=point.3.connected.trianglepath.dotted badge=$inputs"
    while read -r name old new url; do
      line=$(printf -- '--%-20s %s → %s | %s' "$name" "$old" "$new" "$mono")
      [[ $url != - ]] && line+=" sfimage=arrow.up.forward.square href=$url tooltip=\"Open GitHub compare\""
      echo "$line"
    done <"$state/inputs"
  fi

  if ((count > 0)); then
    echo "Packages | sfimage=shippingbox badge=$count"
    sep=
    for kind in "U:Updated:arrow.up.circle:#0a84ff" "D:Downgraded:arrow.down.circle:#ff9f0a" \
      "C:Changed:arrow.left.arrow.right.circle:#8e8e93" "A:Added:plus.circle:#30d158" "R:Removed:minus.circle:#ff453a"; do
      IFS=: read -r tag title icon color <<<"$kind"
      lines=$(grep "^\[$tag" "$state/diff" | sed -E 's/^\[..\] +#[0-9]+ +//; s/ -> / → /g')
      [[ -n $lines ]] || continue
      [[ $sep ]] && echo -----
      sep=1
      echo "--$title $(grep -c . <<<"$lines") | $muted"
      while read -r l; do echo "--$l | $mono sfimage=$icon sfcolor=$color"; done <<<"$lines"
    done
    echo -----
    [[ $closure ]] && echo "--Closure $closure | $muted"
    echo "--Raw nvd diff | sfimage=doc.plaintext $open=$state/diff"
  fi

  if ((${casks:-0} > 0)); then
    echo "Casks | sfimage=macwindow badge=$casks"
    while read -r name old new; do
      printf -- '--%-20s %s → %s | %s sfimage=arrow.up.circle sfcolor=#0a84ff\n' "$name" "$old" "$new" "$mono"
    done <"$state/casks"
  fi
elif [[ -s $state/all-inputs ]]; then
  echo ---
  echo "Inputs | sfimage=point.3.connected.trianglepath.dotted badge=$(grep -c . "$state/all-inputs")"
  while read -r name _ rev url; do
    line=$(printf -- '--%-20s %s | %s' "$name" "$rev" "$mono")
    [[ $url != - ]] && line+=" sfimage=arrow.up.forward.square href=$url tooltip=\"Open GitHub commit\""
    echo "$line"
  done <"$state/all-inputs"
fi
true
