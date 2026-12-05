# Shoestring Players lighting deployment

## Requirements

- Laptop: PowerShell 7 (`pwsh`), Python 3.7+ (`python` on PATH), and OpenSSH (`ssh` and `scp`). Python only modifies the workspace XML and needs no extra packages.
- Raspberry Pi: QLC+ 4, SSH access, Bash, and the standard Linux tools (including `flock`, `base64`, `sha256sum`, and `ip` for IPv4 discovery). No Python or PowerShell is needed on the Pi. The systemd service's `ExecStart` must open the absolute workspace path with `-o` or `--open`. The SSH user must own the workspace, be able to write to its directory, and have permission to stop and restart the service.
- Before deploying, configure a working **DMX USB output on Universe 1** in QLC+ on the target Pi and save the workspace there. If you change adapters, select the new output in QLC+ and save again; neither script needs to change.

The adapter UID (for example, `FT232R USB UART (S/N: …)`) and USB output line can vary. Both scripts copy the entire saved `DMX USB` output from the target Pi, or from the file supplied with `-PiWorkspace`.

## Deploy from the laptop

Both scripts read their deployment settings from [qlc_deploy/Settings.psd1](qlc_deploy/Settings.psd1). Edit that file to change the laptop workspace, SSH target, remote workspace, service, or Art-Net settings. Relative `Workspace` paths are relative to the repository root.

Run from the repository root in PowerShell 7:

```powershell
./deploy-development.ps1
./deploy-production.ps1
```

Development adds an Art-Net input on Universe 1 and enables passthrough to the Pi's USB adapter, even if neither setting is present in the saved Pi workspace. Production removes that input and disables passthrough so the Pi runs the show locally. Both preserve Universe 2's cue-control loopback and leave the laptop workspace untouched.

Before installing, the script atomically replaces a single rolling backup on the Pi at `<workspace>.bak`. If installation or the restart check fails after the service stops, the script restores that backup and attempts to restart QLC+. Older `.bak-*` files from previous script versions are not deleted.

Each run that prepares a workspace prints its own timestamped folder under `build/` in the repository. `configured.qxw` is the file used for upload. `pi-backup.qxw` is the workspace downloaded from the Pi before deployment; the script verifies that the Pi's rollback backup matches it byte for byte before replacing anything. Local artifacts are kept even if installation fails. Fully offline preparation creates only `configured.qxw`, since it does not read from the Pi.

### Laptop Art-Net setup

In the laptop's QLC+ **Inputs/Outputs** tab, set **Universe 1 output** to Art-Net and set the destination to the Pi's LAN IPv4 address. Match the laptop's Art-Net universe to `ArtNetUniverse` in the settings (default `0`); this number is separate from the Pi's saved USB output line. Keep cues stopped on the Pi while using the laptop to drive the lights.

With `ArtNetInterface` blank, development deployment uses the Pi's SSH address if it is IPv4. Over IPv6 SSH, it looks for a single IPv4 address on the SSH interface or, if that cannot be determined, a single IPv4 address on the Pi's active interfaces. If it cannot pick one or Art-Net uses a different network, run `ip -br -4 addr show up` on the Pi and set `ArtNetInterface` to the Pi's address on the Art-Net network. Production does not need an Art-Net address.

### Prepare without installing

`-PrepareOnly` writes to `build/` without uploading or restarting. Add `-PiWorkspace FILE` to use a local copy of the Pi's saved workspace without connecting. `-Output FILE` optionally saves an additional copy outside the run folder.

```powershell
./deploy-development.ps1 -PrepareOnly -PiWorkspace saved-pi.qxw
```

For offline development, set `ArtNetInterface` to the Pi's IPv4 address in `Settings.psd1` first. Production does not need an Art-Net address.

### Deploy without a sudo prompt

For a system service on a Pi with polkit installed, use the included [polkit rule](qlc_deploy/49-qlcplus-deploy.rules). It lets `lights` stop and restart only `qlcplus.service`, without sudo. Both actions are needed because deployment stops QLC+ before swapping the workspace.

Copy the rule from the repository root, then install it once as a Pi administrator:

```powershell
scp ./qlc_deploy/49-qlcplus-deploy.rules lights@shoestring.local:
ssh -t lights@shoestring.local "sudo install -o root -g root -m 0644 49-qlcplus-deploy.rules /etc/polkit-1/rules.d/49-qlcplus-deploy.rules"
```

Then set `PolkitServiceControl = $true` in `Settings.psd1`, leaving `UserService` and `SudoNonInteractive` set to `$false`. If you deploy as a different user or to a different unit, edit the rule before installing it to match `Target` and `Service`. No sudo password is stored by the deployment scripts.

If QLC+ is already a user service, set `UserService = $true` instead. For system services without polkit, the default uses `ssh -t` so `sudo` can prompt on the Pi. If the stop command is denied, the active workspace is not replaced.

For an unattended install, set `SudoNonInteractive` to `$true`. An administrator can use `sudo visudo -f /etc/sudoers.d/qlcplus-deploy` on the Pi to grant passwordless access to just the required commands:

```sudoers
lights ALL=(root) NOPASSWD: /usr/bin/systemctl stop qlcplus.service, /usr/bin/systemctl restart qlcplus.service
```

Adjust the SSH username, service name, and `systemctl` path (check `command -v systemctl` on the Pi) if they differ.

## Tests

From the repository root, run the workspace XML tests. They use local fixtures and do not contact the Pi.

```sh
python -B -m unittest discover -s tests -v
```
