{
  description = "Yottanami's NixOS configuration";

  inputs = {
    # NixOS official package source
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    sops-nix.url  = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # To build from the local checkout instead:
    #   sudo nixos-rebuild switch --flake .#<host> --override-input noteditor path:/home/yottanami/src/personal/noteditor
    noteditor.url = "github:yottanami/noteditor";
    noteditor.inputs.nixpkgs.follows = "nixpkgs";

    # Manage user dotfiles (ssh config/pubkey, OBS profile) declaratively.
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, ... }@inputs:
    let
      mkHost = hostPath: nixpkgs.lib.nixosSystem {
        modules = [ hostPath ];
        specialArgs = { inherit inputs; }; # Pass inputs to host modules
      };
    in {
      nixosConfigurations = {
        yottapersonal = mkHost ./hosts/yottaPersonal;
        yottawork = mkHost ./hosts/yottaWork;
      }
      # The VM's hardware-configuration.nix is generated inside the VM and
      # never committed, so yottavm only exists once it's been copied in
      # and `git add`ed; without it the other hosts still evaluate.
      // nixpkgs.lib.optionalAttrs (builtins.pathExists ./hosts/yottaVM/hardware-configuration.nix) {
        yottavm = mkHost ./hosts/yottaVM;
      };
    };
}
