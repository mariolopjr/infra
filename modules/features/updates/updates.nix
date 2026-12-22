# Pending-update indicator: a user timer builds main's system for this host in the background
# and counts package changes against the running one. A noctalia bar widget shows the count.
# Click: full package list in a terminal, then optional pull + switch. Right click: check now.
{ inputs, ... }:
{
  den.aspects.desktop.provides.to-users.homeManager =
    { lib, pkgs, ... }:
    let
      check = pkgs.writeShellApplication {
        name = "infra-update";
        runtimeInputs = with pkgs; [
          coreutils
          git
          gnugrep
          nvd
        ];
        text = builtins.readFile ./check.sh;
      };
    in
    lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      systemd.user.services.infra-update = {
        Unit.Description = "Build main's system and count pending package updates";
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe check;
          Environment = "PATH=/run/current-system/sw/bin"; # the system's nix, not a nixpkgs one
          Nice = 19;
          IOSchedulingClass = "idle";
        };
      };
      # Hourly is one `git ls-remote` unless main moved, so a merged PR shows up within the hour.
      systemd.user.timers.infra-update = {
        Timer = {
          OnBootSec = "10min";
          OnUnitActiveSec = "1h";
        };
        Install.WantedBy = [ "timers.target" ];
      };

      xdg.dataFile."noctalia/plugins/updates".source = ./plugin;
      xdg.configFile."noctalia/updates.toml".source = (pkgs.formats.toml { }).generate "updates.toml" {
        plugins.enabled = [ "mario/updates" ];
        widget.updates.type = "mario/updates:updates";
        # Noctalia's default end list with updates first.
        bar.main.end = [
          "updates"
          "media"
          "tray"
          "notifications"
          "clipboard"
          "network"
          "bluetooth"
          "volume"
          "brightness"
          "battery"
          "control-center"
          "session"
        ];
      };
    };

  # macOS: a launchd agent catches ~/.config/infra's main up with origin, updates the flake inputs in
  # a worktree of it, builds and diffs, and a SwiftBar menu lists the changes. Update commits the
  # lock, switches, then fast-forwards main to it and pushes.
  den.aspects.workstation.provides.to-users.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      lockDiff = pkgs.writeShellApplication {
        name = "lock-diff";
        runtimeInputs = [ pkgs.jq ];
        text = builtins.readFile ./lock-diff.sh;
      };
      pickBase = pkgs.writeShellApplication {
        name = "pick-base";
        runtimeInputs = [ pkgs.git ];
        text = builtins.readFile ./pick-base.sh;
      };
      check = pkgs.writeShellApplication {
        name = "infra-update";
        runtimeInputs = with pkgs; [
          pickBase
          coreutils
          curl
          git
          gnugrep
          jq
          lockDiff
          nvd
        ];
        text = builtins.readFile ./check-darwin.sh;
      };
      apply = pkgs.writeShellApplication {
        name = "infra-apply";
        runtimeInputs = [ pkgs.git ];
        text = builtins.readFile ./apply-darwin.sh;
      };
      term = pkgs.writeShellApplication {
        name = "infra-term";
        runtimeInputs = [ pkgs.coreutils ];
        text = builtins.readFile ./term-darwin.sh;
      };
      log = "${config.xdg.cacheHome}/infra-update/log";
    in
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      home.packages = [
        pkgs.swiftbar
        apply
        check
      ];
      launchd.agents.infra-update = {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe check) ];
          # The system's nix and darwin-rebuild, not nixpkgs ones
          EnvironmentVariables = {
            PATH = "/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin";
            GIT_SSH_COMMAND = "/usr/bin/ssh"; # fetches origin over SSH; Apple's ssh reads the keychain
          };
          # Upstream moves every hour, so each run downloads: a few times a day is enough
          StartInterval = 6 * 3600;
          RunAtLoad = true;
          ProcessType = "Background";
          LowPriorityIO = true;
          Nice = 19;
          StandardOutPath = log;
          StandardErrorPath = log;
        };
      };
      launchd.agents.swiftbar = {
        enable = true;
        config = {
          # The binary, not `open -a`: launchd owns the process, so a switch that reloads the agent
          # stops the old store path's SwiftBar instead of leaving it beside the new one.
          ProgramArguments = [ "${pkgs.swiftbar}/Applications/SwiftBar.app/Contents/MacOS/SwiftBar" ];
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false; # restart after a crash, not after Quit from the menu
          ProcessType = "Interactive";
        };
      };
      xdg.configFile."swiftbar/infra.1m.sh".source = pkgs.writeShellScript "infra.1m.sh" (
        builtins.replaceStrings
          [ "@apply@" "@term@" "@rev@" ]
          [
            (lib.getExe apply)
            (lib.getExe term)
            # The deployed commit: the plugin is rebuilt with every switch
            (inputs.self.shortRev or inputs.self.dirtyShortRev or "unknown")
          ]
          (builtins.readFile ./plugin.sh)
      );
      targets.darwin.defaults."com.ameba.SwiftBar" = {
        PluginDirectory = "${config.xdg.configHome}/swiftbar";
        SUEnableAutomaticChecks = false; # Nix controls when to update
      };
    };
}
