# tasks keeps a repo's tasks, in .tasks
let
  package =
    { lib, rustPlatform }:
    rustPlatform.buildRustPackage {
      name = "tasks";
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./Cargo.lock
          ./Cargo.toml
          ./src
        ];
      };
      cargoLock.lockFile = ./Cargo.lock;
      env.RUSTFLAGS = "-Dwarnings";
      doCheck = false; # `just test-tasks` drives the program
      meta.mainProgram = "tasks";
    };
in
{
  perSystem = { pkgs, ... }: { packages.tasks = pkgs.callPackage package { }; };

  den.aspects.tasks.homeManager = { pkgs, ... }: {
    home.packages = [ (pkgs.callPackage package { }) ];
  };
}
