# Works out what a host gets from the features ("aspects") it includes.
#
# resolve { aspects, host } where
#   aspects.<name> = {
#     includes = [ "<other aspect>" ];     # optional
#     darwin = <module>; nixos = <module>; homeManager = <module>;   # each optional, any value
#     settings = { ... };                  # optional
#   };
#   host = { name, class = "darwin" | "nixos", includes = [ ... ], settings = { ... }; };   # settings optional
#
# Returns
#   order: names of all aspects the host gets, each once. An aspect comes after everything it includes, and
#     otherwise in the order written (depth first). Aspects may include each other in a circle: an aspect
#     already being visited is skipped.
#   modules: the aspects' modules for the host's class, in `order`.
#   homeModules: their homeManager modules, in `order`.
#   settings: their settings merged in `order`, then the host's. Attribute sets merge at every depth, a list
#     is appended to a list, and anything else is replaced by the later value.
#
# An unknown aspect throws: host "<host>": unknown aspect "<name>" (via <a> -> <b>)
# where the path is how it was reached; without the brackets when the host itself includes it.
# The check in the tests can only see that it throws, but the message is part of the job: `pathOf` returns it
# as a string instead, or null when every aspect exists.
{ lib }:
{
  resolve = { aspects, host }: throw "not written yet";
  pathOf = { aspects, host }: throw "not written yet";
}
