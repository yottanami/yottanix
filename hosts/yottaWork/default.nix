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
    obs-studio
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
}
