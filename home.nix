# Home-manager config for yottanami's user dotfiles.
# Wired in from common.nix (home-manager.users.yottanami = import ./home.nix).
{ config, pkgs, lib, ... }:

{
  home.stateVersion = "24.05"; # nearest valid HM release to system.stateVersion 24.06

  # home-manager tracks master to match nixpkgs-unstable; the release-string
  # check is a false positive for this intentional pairing.
  home.enableNixpkgsReleaseCheck = false;

  # SSH: track the config and PUBLIC key in the repo. The PRIVATE key
  # (~/.ssh/yottanami) is deliberately NOT managed here — copy it in per machine.
  # (System-wide ssh defaults still come from programs.ssh.extraConfig in common.nix.)
  home.file.".ssh/config".source = ./dotfiles/ssh/config;
  home.file.".ssh/yottanami.pub".source = ./dotfiles/ssh/yottanami.pub;

  # OBS "test" profile: seed a MUTABLE copy, because OBS rewrites its own config
  # files while running. Only seeds when the profile is absent, so day-to-day OBS
  # edits are preserved; delete the dir to re-seed from the repo.
  home.activation.seedObsTestProfile =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      base="$HOME/.config/obs-studio/basic"
      if [ ! -e "$base/profiles/test" ]; then
        run mkdir -p "$base/profiles/test"
        run cp -r ${./dotfiles/obs/profiles/test}/. "$base/profiles/test/"
        run chmod -R u+w "$base/profiles/test"
      fi
      if [ ! -e "$base/scenes/test.json" ]; then
        run mkdir -p "$base/scenes"
        run cp ${./dotfiles/obs/scenes/test.json} "$base/scenes/test.json"
        run chmod u+w "$base/scenes/test.json"
      fi
    '';
}
