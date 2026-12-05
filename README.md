# Shoestring Players lighting deployment

## Requirements

- Laptop: PowerShell 7 (`pwsh`), Python 3.7+ (`python` on PATH), and OpenSSH (`ssh` and `scp`). Python only modifies the workspace XML and needs no extra packages.
- Raspberry Pi: QLC+ 4.14 with [Web Access](https://docs.qlcplus.org/v4/advanced/web-interface) enabled (`-w`/`--web`), `curl`, SSH access, Bash, and standard Linux tools (`flock`, `base64`, `sha256sum`, and `ip` for IPv4 discovery). The systemd unit must open the absolute workspace path with `-o` or `--open`. The SSH user must own the workspace and be able to write to its directory. No Python, PowerShell, or sudo is needed on the Pi for web reload.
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

The deployment scripts replace the startup workspace on disk and ask the running QLC+ process to load it through Web Access on the Pi (`WebPort`, default `9999`). They never restart the service. Loading a project clears running cues and unsaved changes; do it between runs, not mid-show. Refresh connected Virtual Console tabs after deployment to confirm the new project loaded.

Before installing, the script atomically replaces a single rolling backup at `<workspace>.bak`. If Web Access rejects the request or becomes unavailable, the script restores the startup file and attempts to reload the backup without restarting. Older `.bak-*` files from previous script versions are not deleted.

Each run that prepares a workspace prints its own timestamped folder under `build/` in the repository. `configured.qxw` is the file used for upload. `pi-backup.qxw` is the workspace downloaded from the Pi before deployment; the script verifies that the Pi's rollback backup matches it byte for byte before replacing anything. Local artifacts are kept even if installation fails. Fully offline preparation creates only `configured.qxw`, since it does not read from the Pi.

For Web Access configured with authentication, put an authorized QLC+ project-loading account in `~/.config/qlc-deploy/web.netrc` on the Pi, readable only by the SSH user (`chmod 600`). Use a `machine 127.0.0.1 login USER password PASSWORD` entry. The web request runs on the Pi over loopback.

### Laptop Art-Net setup

In the laptop's QLC+ **Inputs/Outputs** tab, set **Universe 1 output** to Art-Net and set the destination to the Pi's LAN IPv4 address. Match the laptop's Art-Net universe to `ArtNetUniverse` in the settings (default `0`); this number is separate from the Pi's saved USB output line. Keep cues stopped on the Pi while using the laptop to drive the lights.

With `ArtNetInterface` blank, development deployment uses the Pi's SSH address if it is IPv4. Over IPv6 SSH, it looks for a single IPv4 address on the SSH interface or, if that cannot be determined, a single IPv4 address on the Pi's active interfaces. If it cannot pick one or Art-Net uses a different network, run `ip -br -4 addr show up` on the Pi and set `ArtNetInterface` to the Pi's address on the Art-Net network. Production does not need an Art-Net address.

### Prepare without installing

`-PrepareOnly` writes to `build/` without uploading or restarting. Add `-PiWorkspace FILE` to use a local copy of the Pi's saved workspace without connecting. `-Output FILE` optionally saves an additional copy outside the run folder.

```powershell
./deploy-development.ps1 -PrepareOnly -PiWorkspace saved-pi.qxw
```

For offline development, set `ArtNetInterface` to the Pi's IPv4 address in `Settings.psd1` first. Production does not need an Art-Net address.

### Revert to the Pi's last backup

```powershell
./revert-to-backup.ps1
```

Confirm the prompt to restore the rolling backup (`Aladdin.qxw.bak` by default) and reload it through Web Access. The script leaves the backup intact and does not restart QLC+ or use sudo. If the reload request fails, it puts the pre-revert startup file back if one existed. Use `-WhatIf` to preview without connecting to the Pi.

### Restart QLC+ without deploying

```powershell
./restart-qlcplus.ps1
```

The script warns that restarting will cause the lights to go out. Enter `y` to continue or `n` (or press Enter) to cancel. It uses the service and permissions in `Settings.psd1` and does not upload or replace a workspace.

**When to restart:** Use a restart after updating QLC+ or a plugin it has already loaded, after changing process startup settings (for example the systemd `ExecStart`, environment, or Web Access startup flags), or to recover a hung or crashed QLC+ process. If you edited the systemd unit or a drop-in, run `systemctl daemon-reload` on the Pi with administrator privileges first (`systemctl --user daemon-reload` for a user unit). Ordinary workspace changes—cues, fixtures, Art-Net mappings, and Virtual Console edits—use Web Access reload instead. A bad workspace, wrong web port, or authentication error is not fixed by restarting.

### Restart permissions

For a system service on a Pi with polkit installed, use the included [polkit rule](qlc_deploy/49-qlcplus-deploy.rules). It lets `lights` restart only `qlcplus.service`, without sudo. Replace any earlier version of this rule to remove its separate stop permission.

Copy the rule from the repository root, then install it once as a Pi administrator:

```powershell
scp ./qlc_deploy/49-qlcplus-deploy.rules lights@shoestring.local:
ssh -t lights@shoestring.local "sudo install -o root -g root -m 0644 49-qlcplus-deploy.rules /etc/polkit-1/rules.d/49-qlcplus-deploy.rules"
```

Then set `PolkitServiceControl = $true` in `Settings.psd1`, leaving `UserService` and `SudoNonInteractive` set to `$false`. If you deploy as a different user or to a different unit, edit the rule before installing it to match `Target` and `Service`. No sudo password is stored by the deployment scripts.

If QLC+ is already a user service, set `UserService = $true` instead. For system services without polkit, the restart script uses `ssh -t` by default so `sudo` can prompt on the Pi.

To skip the sudo password prompt (the `y/N` confirmation still applies), set `SudoNonInteractive` to `$true`. An administrator can use `sudo visudo -f /etc/sudoers.d/qlcplus-deploy` on the Pi to grant passwordless access to just this command:

```sudoers
lights ALL=(root) NOPASSWD: /usr/bin/systemctl restart qlcplus.service
```

Adjust the SSH username, service name, and `systemctl` path (check `command -v systemctl` on the Pi) if they differ.

## Tests

From the repository root, run the workspace XML tests. They use local fixtures and do not contact the Pi.

```sh
python -B -m unittest discover -s tests -v
```
