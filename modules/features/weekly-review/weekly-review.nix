# Once a week: what went wrong in the sessions of Claude Code and pi, and what to change in the instructions.
# The proposals are a branch `weekly/<date>` here, the reasons are in ~/.local/state/weekly-review.
{
  den.aspects.workstation.provides.to-users.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      review = pkgs.writeShellApplication {
        name = "weekly-review";
        runtimeInputs = [
          pkgs.claude-code
          pkgs.git
        ];
        text = ''exec ${lib.getExe pkgs.python3} -I ${./weekly-review.py} "$@"'';
      };
      log = "${config.xdg.cacheHome}/weekly-review.log";
    in
    lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      home.packages = [ review ];
      launchd.agents.weekly-review = {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe review) ];
          EnvironmentVariables = {
            # /usr/bin: Claude Code reads its sign-in from the keychain with `security`, and osascript tells the owner
            PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";
            NIX_SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt"; # without it Claude Code trusts no server here
          };
          # Sunday morning, or when the Mac wakes up after it
          StartCalendarInterval = [
            {
              Weekday = 0;
              Hour = 9;
              Minute = 0;
            }
          ];
          ProcessType = "Background";
          LowPriorityIO = true;
          Nice = 19;
          StandardOutPath = log;
          StandardErrorPath = log;
        };
      };
    };
}
