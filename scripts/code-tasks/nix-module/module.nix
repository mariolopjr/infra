# Backup jobs as launchd agents.
#
#   services.backups = {
#     destination = "/Volumes/Backup";           # default for every job, null if not set
#     jobs.photos = {
#       enable = true;                            # default true
#       paths = [ "~/Pictures" ];                 # at least one
#       exclude = [ "*.tmp" ];                    # default none
#       destination = "/Volumes/Other";           # default: the shared one
#       every = "daily";                          # "hourly", "daily", "weekly" or a number of seconds; default "daily"
#       at.hour = 3;                              # 0 to 23, default 0
#       at.minute = 30;                           # 0 to 59, default 0
#     };
#   };
#
# Each enabled job becomes launchd.agents."backup-<name>":
#   ProgramArguments = "/usr/bin/rsync", "-a", "--delete", one "--exclude=<pattern>" per pattern, the paths,
#     then "<destination>/<name>/". A leading "~/" in a path or a destination becomes config.home + "/".
#   hourly: StartCalendarInterval = { Minute = at.minute; }
#   daily: also Hour. weekly: also Weekday = 0.
#   seconds: StartInterval = <n>, and no StartCalendarInterval. The attribute that doesn't apply is absent, not null.
#
# Assertions, only for enabled jobs. `message` names the job in quotes:
#   job "x": no destination      (neither the job's nor the shared one)
#   job "x": no paths
{ config, lib, ... }:
{
  options = {
    home = lib.mkOption { type = lib.types.str; };
    assertions = lib.mkOption { type = lib.types.listOf lib.types.attrs; default = [ ]; };
    launchd.agents = lib.mkOption { type = lib.types.attrsOf lib.types.attrs; default = { }; };
  };

  config = { };
}
