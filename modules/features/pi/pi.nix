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
      # The same text as Claude's agent of that name, with what is different in the sandbox
      agentFile =
        name: agent:
        pkgs.writeText "${name}.md" ''
          ---
          name: ${name}
          description: ${builtins.toJSON agent.description}
          model: ${agent.model}
          tools: ${agent.tools}
          ---
          ${lib.last (lib.splitString "\n---\n" (builtins.readFile ../claude/agents/${agent.like}.md))}
          You work in a sandbox without network. Scratch files go to `$TMPDIR` (`mktemp`), not to `/tmp`. Git can be read as usual (`git log`, `git show`, `git diff`), and only the tool `commit` writes to it. `devenv.nix` and `.envrc` cannot be changed. A task that needs more than that is `STUCK`.
          ${lib.optionalString (agent.like == "coder") ''

            Before you commit, write what you leave open into the epic too: `tasks note <epic id> "..."`. When you fix, the notes of the epic are findings as well: `tasks show <epic id>`.
          ''}'';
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
        agents = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                model = lib.mkOption { type = lib.types.str; };
                description = lib.mkOption {
                  type = lib.types.str;
                  description = "What it is good for. /milestone picks by this.";
                };
                like = lib.mkOption {
                  type = lib.types.str;
                  default = "coder";
                  description = "The agent of Claude Code that it shares its text with.";
                };
                tools = lib.mkOption {
                  type = lib.types.str;
                  default = "read,bash,edit,write,commit";
                };
              };
            }
          );
          default = { };
          description = "Agents for the subagent tool.";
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
        pi.agents = {
          deepseek = {
            model = "opencode-go/deepseek-v4.1-flash:high";
            description = "Quick and cheap, the default. Follows a written design well. Takes the first way that passes, and misses what nobody told it";
          };
          sol-medium = {
            model = "openai/gpt-6.2-sol:medium";
            description = "Costs about six times as much as deepseek. Work across several layers, with the design written down";
          };
          sol-high = {
            model = "openai/gpt-6.2-sol:high";
            description = "The most expensive. Work that needs choices made while it is written, and findings that another agent left";
          };
          reviewer = {
            model = "openai/gpt-6.3-astra:high";
            description = "Reviews finished commits of a milestone it has not seen before, and then the fixes";
            like = "reviewer";
            tools = "read,bash";
          };
        };
        # Instructions, skills, commands and rules come from the files Claude Code uses
        home.file =
          lib.mapAttrs' (
            name: agent: lib.nameValuePair ".pi/agent/agents/${name}.md" { source = agentFile name agent; }
          ) config.pi.agents
          // {
            ".pi/agent/models.json".source = json.generate "pi-models.json" config.pi.models;
            ".pi/agent/extensions/box.ts".source = pkgs.replaceVars ./extensions/box.ts {
              box = lib.getExe' box "box";
            };
            ".pi/agent/extensions/rules.ts".source = ./extensions/rules.ts;
            ".pi/agent/extensions/commit.ts".source = pkgs.replaceVars ./extensions/commit.ts {
              git = lib.getExe pkgs.git;
            };
            # Comes with pi as an example. Runs agents, alone or in a chain
            ".pi/agent/extensions/subagent".source =
              "${pkgs.pi-coding-agent}/lib/node_modules/pi-monorepo/examples/extensions/subagent";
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
