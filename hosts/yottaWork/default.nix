{ config, pkgs, lib, inputs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../common.nix
  ];

  networking.hostName = "yottawork";

  # Work-only packages (merged with common.nix's user package list).
  users.users.yottanami.packages = with pkgs; [
    graphviz
    plantuml
    libreoffice
    brave
    git
    pavucontrol
    saml2aws
    slack
    kazam
    jetbrains.idea
    firefox
    typescript
    typescript-language-server
    svelte-language-server
    antlr4
    zoom-us
    maven
    pre-commit
    postman
    aider-chat-full
    awscli2
    terragrunt
    obs-cmd # macropad: drive OBS (scene switch, record toggle) over obs-websocket
  ];

  programs.obs-studio = {
    enable = true;
    enableVirtualCamera = true;
    plugins = with pkgs.obs-studio-plugins; [
      droidcam-obs
    ];
  };

  services.xserver.xkb.layout = "us,ir";
  services.xserver.xkb.options = "grp:alt_caps_toggle";

  # The Elgato Prompter is a DisplayLink USB display (vendor 17e9), not a plain
  # HDMI/DP monitor: it only lights up once the proprietary DisplayLink driver +
  # evdi module feed it a video stream.  Listing "displaylink" pulls in the
  # driver, the evdi kernel module, and the dlm.service.  "modesetting" stays
  # first so the Intel GPU keeps driving the internal panel.  The driver
  # downloads itself (the overlay in common.nix, ideas#1186).
  services.xserver.videoDrivers = [ "modesetting" "displaylink" ];
}
