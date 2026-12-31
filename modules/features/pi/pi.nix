# pi coding agent. ~/.pi/agent stays mutable: pi writes sessions, auth and settings.json there.
{ inputs, ... }:
let
  # From nixpkgs master for the same reason as claude-code (see claude.nix).
  overlay.nixpkgs.overlays = [
    (final: _: {
      pi-coding-agent =
        final.callPackage "${inputs.nixpkgs-master}/pkgs/by-name/pi/pi-coding-agent/package.nix"
          { };
    })
  ];
in
{
  den.default.nixos = overlay;
  den.default.darwin = overlay;

  den.aspects.pi.provides.to-users.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      json = pkgs.formats.json { };
      # Runs a command that can only touch the repo it starts in
      box = pkgs.runCommand "box" { buildInputs = [ pkgs.python3 ]; } ''
        install -D ${pkgs.replaceVars ./box.py { git = lib.getExe pkgs.git; }} $out/libexec/box.py
        install -D ${./box-bin/swift} $out/libexec/box-bin/swift
        patchShebangs $out/libexec/box.py
        mkdir $out/bin
        ln -s $out/libexec/box.py $out/bin/box
      '';
      mergeSettings = pkgs.writeShellApplication {
        name = "pi-settings";
        runtimeInputs = [ pkgs.jq ];
        text = builtins.readFile ../claude/activate-settings.sh;
      };
      ponytail = config.home.file.".claude/ponytail/skills/ponytail/SKILL.md".source;
      link = dir: {
        source = dir;
        recursive = true;
      };
    in
    {
      options.pi = {
        settings = lib.mkOption {
          inherit (json) type;
          description = "Top-level keys merged into ~/.pi/agent/settings.json on activation.";
        };
        models = lib.mkOption {
          inherit (json) type;
          default = { };
          description = "~/.pi/agent/models.json.";
        };
      };

      config = {
        home.packages = [
          box
          pkgs.pi-coding-agent
        ];
        # Off, so that without the box extension there are no tools rather than unboxed ones
        pi.settings.defaultTools = [ ];
        # What /model offers first; Tab there shows the rest. ChatGPT Plus and OpenCode Go, signed in with /login
        pi.settings.enabledModels = [
          "openai/gpt-6.3-astra"
          "openai/gpt-6.2-sol"
          "opencode-go/deepseek-v4.1-flash"
          "opencode-go/kimi-k3.1-pro"
        ];
        pi.settings.modelThinkingLevels."openai/gpt-6.2-sol" = "medium";
        # Instructions, skills, commands and rules come from the files Claude Code uses
        home.file = {
          ".pi/agent/models.json".source = json.generate "pi-models.json" config.pi.models;
          ".pi/agent/extensions/box.ts".source = pkgs.replaceVars ./extensions/box.ts {
            box = lib.getExe' box "box";
          };
          ".pi/agent/extensions/rules.ts".source = ./extensions/rules.ts;
          ".pi/agent/AGENTS.md".source = ../claude/CLAUDE.md;
          ".pi/agent/APPEND_SYSTEM.md".source = pkgs.runCommand "APPEND_SYSTEM.md" { } ''
            install -D ${ponytail} home/.claude/ponytail/skills/ponytail/SKILL.md
            HOME=$PWD/home bash ${../claude/hooks/ponytail.sh} > $out
            grep -q 'PONYTAIL MODE ACTIVE' $out
          '';
          ".pi/agent/prompts" = link ../claude/commands;
          ".pi/agent/skills" = link ../claude/skills;
          ".pi/agent/skills/ponytail-review/SKILL.md".source =
            config.home.file.".claude/skills/ponytail-review/SKILL.md".source;
        };
        home.activation.piSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${lib.getExe mergeSettings} ${json.generate "pi-settings.json" config.pi.settings} ~/.pi/agent/settings.json
        '';
      };
    };
}
