# Shoestring Players lighting deployment

## Requirements

- Laptop: Python 3.7+ and OpenSSH (`ssh` and `scp`) on your PATH. No Python packages to install.
- Raspberry Pi: QLC+ 4, Python 3.7+, SSH access, and a systemd service whose `ExecStart` opens the absolute workspace path with `-o` or `--open`. The SSH user must own the workspace and be able to write to its directory. For a system service, it also needs non-interactive `sudo` permission to stop and restart that service.
- Before deploying, configure a working **DMX USB output on Universe 1** in QLC+ on the target Pi and save the workspace there. If you change adapters, select the new output in QLC+ and save again; neither script needs to change.

[OnPiWorkspaceExample.qxw](OnPiWorkspaceExample.qxw) shows one Pi's saved mapping: `UID="FT232R USB UART (S/N: BH00RY7P)"` and `Line="0"`. The adapter UID (including its serial number) and USB output line can vary. Both scripts copy the entire saved `DMX USB` output from the target Pi, or from the file supplied with `--pi-workspace`. They don't use the checked-in example by default.

## Deploy from the laptop

Run from the repository root:

```sh
python deploy-development.py Aladdin.qxw
python deploy-production.py Aladdin.qxw
```

Development adds an Art-Net input on Universe 1 and enables passthrough to the Pi's USB adapter. Production removes that input and disables passthrough so the Pi runs the show locally. Both preserve Universe 2's cue-control loopback and leave the laptop workspace untouched.

Before installing, the script backs up the Pi's current workspace to `<workspace>.bak-<token>`. If installation or the restart check fails after the service stops, the script restores the backup and attempts to restart QLC+.

### Laptop Art-Net setup

In the laptop's QLC+ **Inputs/Outputs** tab, set the **Universe 1 output** to Art-Net. Set the destination to the Pi's LAN IPv4 address and select **Art-Net universe 0**. This Art-Net number is separate from the Pi's saved USB output line. Keep cues stopped on the Pi while using the laptop to drive the lights.

### Defaults and overrides

- `--target`: `lights@shoestring.local`; set to `user@hostname` or `user@IPv4` to override it.
- `--service`: `qlcplus.service`; add `--user-service` for a user unit instead of the default system unit.
- `--remote-workspace`: `/home/lights/Aladdin.qxw`; override with the absolute `.qxw` path that the service loads.
- `--artnet-interface`: development only. By default, uses the Pi's address from the SSH connection. Supply the Pi's LAN IPv4 address explicitly if the SSH address is different or not IPv4.
- `--output FILE`: save a local copy. With `--prepare-only`, it is required and nothing is uploaded or restarted. Add `--pi-workspace FILE` to use a local copy of the Pi's saved workspace without connecting over SSH:

```sh
python deploy-development.py Aladdin.qxw --prepare-only --pi-workspace saved-pi.qxw --artnet-interface 192.0.2.10 --output Aladdin-development.qxw
```

Replace `192.0.2.10` with the Pi's actual IPv4 address. For offline production, use `deploy-production.py` and omit `--artnet-interface`.

## Tests

From the repository root, run the workspace XML tests. They use local fixtures and do not contact the Pi.

```sh
python -B -m unittest discover -s tests -v
```
