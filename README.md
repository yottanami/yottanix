# yottanix

My NixOS configuration, as a flake, for three hosts: `yottapersonal`,
`yottawork` and `yottavm` (a VM for trying changes before switching the
laptops). Settings shared by all of them live in `common.nix`; each host's
own are in `hosts/<Host>/default.nix`.

Run the commands below from the repo root.

## Switch a host

```sh
sudo nixos-rebuild switch --flake .#yottapersonal
sudo nixos-rebuild switch --flake .#yottawork
sudo nixos-rebuild switch --flake .#yottavm
```

## Check before switching

```sh
nix flake check
nixos-rebuild dry-build --flake .#yottapersonal
```

`dry-build` evaluates the host and lists what would be built or downloaded,
without changing the system. Use the host you're about to switch.

## Update the inputs

All of them (nixpkgs, sops-nix, noteditor):

```sh
nix flake update
```

Just noteditor:

```sh
nix flake update noteditor
```

Both rewrite `flake.lock`; commit it with the change.

## Build with the local noteditor checkout

The `noteditor` input follows GitHub. To try uncommitted noteditor changes,
point it at the local checkout for one build, without touching `flake.lock`:

```sh
sudo nixos-rebuild switch --flake .#yottapersonal --override-input noteditor path:/home/yottanami/src/personal/noteditor
```

## Set up the VM host

`yottavm` only exists once the VM's own `hardware-configuration.nix` is in
the repo, so it's added from inside the VM.

1. Create the VM with UEFI firmware: `common.nix` uses systemd-boot, which
   won't boot under BIOS. In virt-manager, set Firmware to "UEFI" (OVMF)
   under Overview before the first boot.
2. Install NixOS in it from the installer as usual, then generate its
   hardware configuration:
   ```sh
   sudo nixos-generate-config
   ```
3. Copy it into this repo, in the VM, and track it (a flake only sees files
   git tracks):
   ```sh
   cp /etc/nixos/hardware-configuration.nix hosts/yottaVM/
   git add hosts/yottaVM/hardware-configuration.nix
   ```
   Leave it staged, but don't commit it: the generated file stays out of
   the repo. A plain `git commit` in this checkout would include it, so
   commit other changes here with their paths (`git commit flake.lock`).
4. Put the DisplayLink driver zip in the VM's store, as on the laptops:
   `common.nix` builds the driver, and its EULA keeps Nix from fetching it.
   The store path depends on the file's name, so it must be the name the
   build asks for (`displaylink-620.zip` on the current nixpkgs; the error
   message names it if that changes). Either download it under that name:
   ```sh
   nix-prefetch-url --name displaylink-620.zip https://www.synaptics.com/sites/default/files/exe_files/2025-09/DisplayLink%20USB%20Graphics%20Software%20for%20Ubuntu6.2-EXE.zip
   ```
   or, with the zip already downloaded from the Synaptics site, rename it
   and add it:
   ```sh
   mv "DisplayLink USB Graphics Software for Ubuntu6.2-EXE.zip" displaylink-620.zip
   nix-prefetch-url file://$PWD/displaylink-620.zip
   ```
5. Switch:
   ```sh
   sudo nixos-rebuild switch --flake .#yottavm
   ```
