# Technical reference: QLC+ deployment

[Wiki home](README.md) · [Troubleshooting](TROUBLESHOOTING.md) · [Restore a working show](RECOVERY.md)

This page is for maintaining the setup. You don't need it for a normal show or update; follow [Edit, test, and run the show](UPDATE-THE-SHOW.md) instead.

## Laptop requirements

- QLC+ 4.14 to open and edit the show.
- PowerShell 7 (`pwsh`), not Windows PowerShell 5.1.
- Python 3.7 or later, available as `python` on PATH. No extra Python packages are needed.
- OpenSSH Client (`ssh` and `scp`). On Windows, install it as an optional feature if those commands are missing.

## Pi requirements

- QLC+ 4.14 running under systemd with [Web Access](https://docs.qlcplus.org/v4/advanced/web-interface) enabled (`-w` or `--web`).
- The systemd unit must explicitly open the configured workspace with `-o` or `--open` and its full path. The file must be a regular file, not a symlink. The SSH user must own the workspace and be able to write to its parent directory.
- SSH access, Bash, `curl`, and standard Linux tools including `flock`, `base64`, `sha256sum`, and `ip` for IPv4 discovery. The Pi does not need Python or PowerShell.
- A saved Pi workspace with a working DMX USB output on Universe 1. See [Art-Net and DMX](#art-net-and-dmx).

To check the service and its startup command on the Pi:

```bash
systemctl status qlcplus.service
systemctl show qlcplus.service --property=ExecStart --value
```

Use the configured service name and add `--user` after `systemctl` for a user unit.

## Deployment settings

Edit [qlc_deploy/Settings.psd1](../../qlc_deploy/Settings.psd1). The project ships with these values:

- `Workspace`: `Aladdin.qxw`. Relative paths are resolved from the project folder.
- `Target`: `lights@shoestring.local`. Use `user@hostname` or `user@IPv4`, for example `lights@192.168.50.205`.
- `RemoteWorkspace`: `/home/lights/Aladdin.qxw`. Must be an absolute `.qxw` path without spaces or special characters.
- `Service`: `qlcplus.service`. `UserService` defaults to `$false`; set it to `$true` only for a user unit.
- `WebPort`: `9999`. Must match the Pi's QLC+ Web Access port.
- `ArtNetInterface`: `192.168.50.205`. This is the Pi address on the lighting network; an empty string enables auto-detection.
- `ArtNetUniverse`: `0`. This is the Art-Net universe number, not the USB output line.
- `PolkitServiceControl` and `SudoNonInteractive`: both `$false`. These only affect the explicit restart script; see [Restart permissions](#restart-permissions).

## Web Access

On the Pi, `curl -f http://127.0.0.1:9999/` checks the default port. Substitute the configured port if it differs. An HTTP `401` or `403` points to access or permissions, not a missing server.

If Web Access requires a login, create `~/.config/qlc-deploy/web.netrc` in the Pi SSH user's home directory with an account allowed to load projects:

```text
machine 127.0.0.1 login USER password PASSWORD
```

Keep the file on the Pi. Run `chmod 600 ~/.config/qlc-deploy/web.netrc` there so only its owner can read or write it. To test with that account, run curl as the SSH user and add `--netrc-file "$HOME/.config/qlc-deploy/web.netrc"`.

## Art-Net and DMX

- Both modes copy the entire saved **DMX USB** output from Universe 1 (XML ID `0`) on the Pi. The adapter UID (for example, `FT232R USB UART (S/N: …)`) and output line can vary. When swapping adapters, select the new output on the Pi and save the workspace before deploying.
- **Development** adds an Art-Net input on Universe 1 and enables passthrough to the USB adapter. Set the laptop's Universe 1 output to Art-Net and use the Pi address and Art-Net universe printed by the deployment. Keep the Pi's cues stopped while controlling the lights from the laptop.
- **Production** removes the Art-Net input on Universe 1 and disables passthrough. It does not need an Art-Net address. Both modes preserve Universe 2's cue-control loopback and leave the laptop workspace untouched.

If `ArtNetInterface` is blank, the script uses the Pi's SSH address when it's IPv4. Over IPv6 SSH, it tries to find a single IPv4 address on the SSH interface, then a single IPv4 address across the active interfaces. To set the address manually, run `ip -br -4 addr show up` on the Pi. Enter the dotted IPv4 address for the lighting network without its prefix length (such as `/24`).

## Backups and build files

- On the laptop, each preparation gets a `build/YYYYMMDD-HHmmssZ-<mode>-<token>/` folder. `configured.qxw` is the prepared upload. `pi-backup.qxw` is the copy read from the Pi before deployment and is omitted for fully offline preparation. Files already created are kept if deployment fails.
- On the Pi, the backup is the workspace path plus `.bak` (`/home/lights/Aladdin.qxw.bak` by default). It's replaced before each install, not accumulated by date. Older `.bak-*` files left by earlier versions are not deleted automatically.
- `./revert-to-backup.ps1` restores the rolling backup and reloads it without changing the backup. If that reload fails and there was a startup file before the revert, the helper attempts to put that file back and reload it. Use `./revert-to-backup.ps1 -WhatIf` to preview without connecting to the Pi.

## Prepare without deploying

Run from the project folder on the laptop:

```powershell
./deploy-production.ps1 -PrepareOnly
./deploy-development.ps1 -PrepareOnly -PiWorkspace ./saved-pi.qxw
```

`-PrepareOnly` reads the Pi's saved USB configuration but does not upload or reload. Add `-PiWorkspace` with a local copy of that saved workspace to avoid connecting to the Pi. For offline development, set `ArtNetInterface` to the Pi's IPv4 address first. `-Output FILE` saves an additional copy at the given path.

## Service restarts

Routine deploys and restores reload the project without restarting QLC+ or using `sudo`. Use `./restart-qlcplus.ps1` only when needed, such as after a QLC+ update or startup configuration change, or to recover a frozen service. **Restarting makes the lights go out.** The script asks for confirmation before contacting the Pi and does not replace the workspace.

If the systemd unit or one of its drop-ins changed, reload the unit definitions first with `sudo systemctl daemon-reload` on the Pi (`systemctl --user daemon-reload` for a user unit).

### Restart permissions

- For a user unit, set `UserService = $true`.
- For a system unit, the default uses `ssh -t` so `sudo` can prompt. The scripts don't store a sudo password.
- On a Pi with polkit, a Pi administrator can install the included [polkit rule](../../qlc_deploy/49-qlcplus-deploy.rules) in `/etc/polkit-1/rules.d/`. It allows only `lights` to restart `qlcplus.service`. Adjust the rule if the user or unit differs, then set `PolkitServiceControl = $true` with `UserService` and `SudoNonInteractive` set to `$false`.
- If an administrator has granted passwordless sudo for the exact restart command, `SudoNonInteractive = $true` selects `sudo -n`. If the Pi says a password is required, set it back to `$false` to restore the prompt.

## How deployment works

- [Deploy.psm1](../../qlc_deploy/Deploy.psm1) handles SSH, file transfer, and build files on the laptop. [workspace.py](../../qlc_deploy/workspace.py) only transforms and validates QLC+ 4 workspace XML on the laptop.
- [pi-deploy.sh](../../qlc_deploy/pi-deploy.sh) runs over SSH. It locks the workspace during install and restore, verifies SHA-256 hashes during install, and replaces the file atomically. If the reload fails after an install, it attempts to restore the previous file and reload it. If that second reload fails, the startup file and the running project can differ.
- To reload, the helper sends a multipart `POST` to `http://127.0.0.1:<WebPort>/loadProject`. The `qlcprj` form field contains the workspace and an extra trailing CRLF for QLC+ 4.14's multipart parser; the saved file is not padded. The XML helper uses character references to preserve whitespace that QLC+ would otherwise collapse during a web upload. The helper checks the project-load response, confirms the service is active, and checks that Web Access still responds. Refresh the browser to verify that the expected project is running.
- For the reconstructed Aladdin example and notes about the custom web display, see [Aladdin development example](../Aladdin-Dev-Example.md). This is not the active show file.

### Offline tests

Run from the project folder. These tests use local workspace fixtures and don't contact the Pi.

```powershell
python -B -m unittest discover -s tests -v
```
