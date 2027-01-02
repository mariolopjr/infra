# Rex (Superlogical). Hosts include it; it reaches each of their users.
{ inputs, ... }:
let
  # Rex's guide for agents, for Claude and for pi and the others that read ~/.agents. The one from `rex skill setup` only
  # says to run rex for the guide, which pi's sandbox can't do. Pi also learns which pane it runs in.
  agents =
    pkgs: rex:
    let
      file = {
        force = true; # replaces the copy from `rex skill setup`
        source = pkgs.runCommand "rex-skill.md" { } ''
          {
            echo '---'
            echo 'name: rex'
            echo 'description: Use the rex CLI to manage Rex sessions, open tabs, arrange panes, run commands, inspect terminal output, and control connected Rex apps.'
            echo '---'
            ${rex} skill show
          } > $out
          grep -q REX_BLOCK $out
        '';
      };
    in
    {
      ".claude/skills/rex/SKILL.md" = file;
      ".agents/skills/rex/SKILL.md" = file;
      ".pi/agent/extensions/rex.ts".source = pkgs.replaceVars ./pi.ts { inherit rex; };
    };
in
{
  flake-file.inputs.rex = {
    # Pinned for the 1.1 blocks preview. Back to stable: rex/nix/stable.tar.gz, and drop `pinned` from app.json
    url = "https://pkgs.superlogical.com/rex/nix/preview/1.1.0-preview.4.tar.gz";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.rex.provides.to-users =
    { host, ... }:
    {
      homeManager =
        { lib, pkgs, ... }:
        {
          imports = [ inputs.rex.homeManagerModules.default ];
          programs.rex = {
            enable = true;
            config = ./init.lua;
          };
          xdg.configFile."rex/board/block.lua".source = pkgs.replaceVars ./board/block.lua {
            tasks = lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.tasks;
          };
        };
      includes = [
        (
          if host.class == "nixos" then
            {
              homeManager =
                { config, pkgs, ... }:
                {
                  services.rex.enable = true;
                  programs.ssh.enable = true; # rex adds its SSH fallback to ~/.ssh/config
                  home.file = agents pkgs "${config.programs.rex.package}/bin/rex";
                };
              # Keep the user service (and its sessions) running while logged out.
              user.linger = true;
            }
          else
            {
              # Rex.app bundles the client, the server helper and its rex CLI.
              homeManager =
                { pkgs, ... }:
                let
                  rexApp = pkgs.stdenvNoCC.mkDerivation (
                    let
                      app = builtins.fromJSON (builtins.readFile ./app.json); # bumped by scripts/update-rex-app.sh
                    in
                    {
                      pname = "rex-app";
                      inherit (app) version;
                      src = pkgs.fetchurl { inherit (app) url hash; };
                      nativeBuildInputs = [ pkgs.undmg ];
                      sourceRoot = "Rex.app";
                      dontFixup = true; # any byte change breaks the code signature
                      installPhase = ''
                        mkdir -p $out/Applications/Rex.app $out/bin
                        cp -R . $out/Applications/Rex.app
                        ln -s "$out/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex" $out/bin/rex
                      '';
                    }
                  );
                in
                {
                  programs.rex.package = null;
                  home.packages = [ rexApp ];
                  # Rex iOS looks for the CLI on the non-interactive SSH PATH or here.
                  home.file = agents pkgs "${rexApp}/bin/rex" // {
                    ".local/bin/rex".source = "${rexApp}/bin/rex";
                  };
                  # Nix controls when to update.
                  targets.darwin.defaults."com.superlogical.rex" = {
                    SUEnableAutomaticChecks = false;
                    SUAutomaticallyUpdate = false;
                  };
                };
            }
        )
      ];
    };
}
