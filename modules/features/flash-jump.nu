# flash-style label jump: alt+s labels each word's first char, press a label to move there. Pressing any other key cancels.
def flash-jump [] {
  let labels = [f j d k s l a g h w e r u i o p]
  # Literal uppercase: str uppercase/upcase differ across nushell versions (Pi's nixpkgs lags)
  let shown = [F J D K S L A G H W E R U I O P]
  let chars = (commandline | split chars)
  let starts = ($chars | enumerate | where {|c|
    $c.item !~ '\s' and ($c.index == 0 or ($chars | get ($c.index - 1)) =~ '\s')
  } | get index | first ($labels | length))
  if ($starts | length) < 2 { return }
  let painted = ($chars | enumerate | each {|c|
    let i = ($starts | enumerate | where item == $c.index | get index.0?)
    if $i == null { $c.item } else { $"(ansi -e '7m')($shown | get $i)(ansi reset)" }
  } | str join)
  print -n $"\r(ansi erase_line)  ($painted)"
  let key = (input -n 1 -s)
  print -n $"\r(ansi erase_line)"
  let i = ($labels | enumerate | where {|l| $l.item == $key or ($shown | get $l.index) == $key } | get index.0?)
  if $i != null and $i < ($starts | length) { commandline set-cursor ($starts | get $i) }
}
$env.config.keybindings = ($env.config.keybindings | append {
  name: flash_jump
  modifier: alt
  keycode: char_s
  mode: [emacs vi_insert vi_normal]
  event: { send: executehostcommand, cmd: "flash-jump" }
})
