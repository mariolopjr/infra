let
  lib = import <nixpkgs/lib>;
  inherit (import ./resolve.nix { inherit lib; }) resolve pathOf;
  aspects = {
    base = { darwin = "base-d"; nixos = "base-n"; settings = { shell = "zsh"; tags = [ "base" ]; ui.font.size = 12; }; };
    git = { includes = [ "base" ]; homeManager = "git-h"; settings.ui.font.name = "Menlo"; };
    editor = { includes = [ "git" "theme" ]; homeManager = "editor-h"; settings.tags = [ "editor" ]; };
    theme = { includes = [ "editor" ]; darwin = "theme-d"; settings = { shell = "nu"; ui.dark = true; }; };
    self.includes = [ "self" ];
    empty = { };
    broken.includes = [ "empty" "half" ];
    half.includes = [ "missing" ];
  };
  run = host: resolve { inherit aspects; host = { name = "mac"; class = "darwin"; } // host; };
  path = includes: pathOf { inherit aspects; host = { name = "mac"; class = "darwin"; inherit includes; }; };
in
lib.runTests {
  testNone = {
    expr = run { includes = [ ]; };
    expected = { order = [ ]; modules = [ ]; homeModules = [ ]; settings = { }; };
  };
  testDependenciesFirst = {
    expr = (run { includes = [ "git" "base" "empty" ]; }).order;
    expected = [ "base" "git" "empty" ];
  };
  testCircle = {
    expr = (run { includes = [ "editor" "self" ]; }).order;
    expected = [ "base" "git" "theme" "editor" "self" ];
  };
  testCircleFromTheOtherSide = {
    expr = (run { includes = [ "theme" ]; }).order;
    expected = [ "base" "git" "editor" "theme" ];
  };
  testModulesByClass = {
    expr = { inherit (run { includes = [ "editor" ]; }) modules homeModules; };
    expected = { modules = [ "base-d" "theme-d" ]; homeModules = [ "git-h" "editor-h" ]; };
  };
  testOtherClass = {
    expr = (run { class = "nixos"; includes = [ "editor" ]; }).modules;
    expected = [ "base-n" ];
  };
  testSettings = {
    expr = (run { includes = [ "editor" ]; settings = { tags = [ "mac" ]; ui.font.size = 14; ui.dark = { auto = true; }; }; }).settings;
    expected = {
      shell = "nu";
      tags = [ "base" "editor" "mac" ];
      ui = { dark.auto = true; font = { name = "Menlo"; size = 14; }; };
    };
  };
  testUnknown = {
    expr = (builtins.tryEval (builtins.deepSeq (run { includes = [ "broken" ]; }).order true)).success;
    expected = false;
  };
  testMessages = {
    expr = map path [ [ "git" "nope" ] [ "git" "broken" ] [ "editor" "self" ] ];
    expected = [
      ''host "mac": unknown aspect "nope"''
      ''host "mac": unknown aspect "missing" (via broken -> half)''
      null
    ];
  };
}
