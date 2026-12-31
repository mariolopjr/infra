# Key bindings

One statement per line. Blank lines are ignored, and `#` starts a comment, except inside quotes or as a key.

    bind ctrl+k ctrl+s save          # a sequence of one or more keys, then an action
    bind ctrl+shift+p open "a b"     # an action can take one quoted argument, with \" and \\ inside
    bind # comment-line              # directly after `bind` or another key, `#` is the key itself
    unbind ctrl+k ctrl+s

**Keys** are modifiers joined by `+`, then a key: one character, or one of `enter`, `tab`, `esc`, `space`,
`up`, `down`, `left`, `right`, `f1` to `f12`. Modifiers are `ctrl`, `alt`, `shift` and `cmd`, in any order, each
at most once. Modifiers and key names can be in any letter case. `ctrl++` is ctrl and the plus key. An upper case letter means the same as
shift and the lower case one.

**Actions** are two or more lower case letters, digits or `-`, starting with a letter, and are not a key name.
That is how the end of the key sequence is found.

**Rules**
- Binding the same sequence again replaces the earlier action.
- A sequence can't be the start of another one: with `ctrl+k` bound, `ctrl+k ctrl+s` could never fire. The
  later line is the error, and it names the (first) line it clashes with. Unbinding the first one lifts this.
- Unbinding a sequence that isn't bound is an error.
- Every bad line is reported, in order, with its line number: the first problem from the left. Good lines still count.
- With no key before it, a word that looks like an action means the key is missing, and any other word is a bad key.
  After a key, a word that is neither a key nor an action is a bad action.
