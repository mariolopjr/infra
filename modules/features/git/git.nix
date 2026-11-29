{
  den.aspects.git.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        pkgs.delta # core.pager
        pkgs.difftastic # diff.tool
        pkgs.git-lfs # filter.lfs
        (pkgs.writeShellScriptBin "git-ssh-sign" (builtins.readFile ./git-ssh-sign.sh)) # gpg.ssh.program
      ];
      xdg.configFile."git/config".source = ./config;
      xdg.configFile."git/ignore".source = ./ignore;
    };
}
