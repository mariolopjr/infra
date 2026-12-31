let
  lib = import <nixpkgs/lib>;
  eval =
    backups:
    (lib.evalModules {
      modules = [
        ./module.nix
        { home = "/Users/me"; }
        { services.backups = backups; }
      ];
    }).config;
  agents = backups: (eval backups).launchd.agents;
  failed = backups: map (a: a.message) (lib.filter (a: !a.assertion) (eval backups).assertions);
  fails = backups: !(builtins.tryEval (builtins.deepSeq (agents backups) true)).success;
  schedule = job: removeAttrs (agents { destination = "/d"; jobs.a = { paths = [ "/x" ]; } // job; }).backup-a [ "ProgramArguments" ];
in
lib.runTests {
  testNothing = {
    expr = agents { };
    expected = { };
  };
  testFullJob = {
    expr = agents {
      destination = "~/Backup";
      jobs.photos = {
        paths = [ "~/Pictures" "/opt/~/x" ];
        exclude = [ "*.tmp" "a b" ];
        at = { hour = 3; minute = 30; };
      };
      jobs.off = { enable = false; paths = [ "/x" ]; };
    };
    expected.backup-photos = {
      ProgramArguments = [
        "/usr/bin/rsync" "-a" "--delete" "--exclude=*.tmp" "--exclude=a b"
        "/Users/me/Pictures" "/opt/~/x" "/Users/me/Backup/photos/"
      ];
      StartCalendarInterval = { Hour = 3; Minute = 30; };
    };
  };
  testOwnDestination = {
    expr = lib.last (agents { destination = "/d"; jobs.a = { paths = [ "/x" ]; destination = "/e"; }; }).backup-a.ProgramArguments;
    expected = "/e/a/";
  };
  testHourly = {
    expr = schedule { every = "hourly"; at.minute = 5; };
    expected.StartCalendarInterval.Minute = 5;
  };
  testWeekly = {
    expr = schedule { every = "weekly"; };
    expected.StartCalendarInterval = { Weekday = 0; Hour = 0; Minute = 0; };
  };
  testSeconds = {
    expr = schedule { every = 900; };
    expected.StartInterval = 900;
  };
  testAssertions = {
    expr = failed {
      jobs.a.paths = [ "/x" ];
      jobs.b = { };
      jobs.c = { destination = "/d"; };
      jobs.d.enable = false;
    };
    expected = [ ''job "a": no destination'' ''job "b": no destination'' ''job "b": no paths'' ''job "c": no paths'' ];
  };
  testGoodJobsPassAssertions = {
    expr = failed { destination = "/d"; jobs.a.paths = [ "/x" ]; };
    expected = [ ];
  };
  testBadValues = {
    expr = map fails [
      { destination = "/d"; jobs.a = { paths = [ "/x" ]; every = "monthly"; }; }
      { destination = "/d"; jobs.a = { paths = [ "/x" ]; every = 0; }; }
      { destination = "/d"; jobs.a = { paths = [ "/x" ]; at.hour = 24; }; }
      { destination = "/d"; jobs.a = { paths = [ "/x" ]; at.minute = -1; }; }
      { destination = "/d"; jobs.a = { paths = [ "/x" ]; evry = "daily"; }; }
    ];
    expected = [ true true true true true ];
  };
}
