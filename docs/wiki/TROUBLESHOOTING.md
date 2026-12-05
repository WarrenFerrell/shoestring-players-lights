# Troubleshooting the lights

[Wiki home](README.md) · [Restore a working show](RECOVERY.md) · [Technical reference](TECHNICAL.md)

Run laptop commands from the project folder. If a deployment fails, look for the first error above the final `failed (exit ...)` line.

## The command won't run

- **`pwsh` not found or the script says it needs version 7:** Install PowerShell 7 and open it with `pwsh`.
- **`python`, `ssh`, or `scp` not found:** Check the [laptop requirements](TECHNICAL.md#laptop-requirements), then open a new PowerShell window.
- **The deploy script isn't recognized:** Include `./` before its name and make sure you can see the file in the folder you opened. If PowerShell says scripts are disabled, ask whoever manages the laptop to check its script policy.
- **`Aladdin.qxw` not found or invalid:** Make sure you saved the show as a QLC+ 4 workspace. If you renamed or moved it, check the `Workspace` [setting](TECHNICAL.md#deployment-settings).
- **`Invalid arguments for workspace installation`:** Make sure the scripts and the `qlc_deploy` folder came from the same version of the project. Open a new PowerShell window and try again.

## The laptop can't reach the Pi

Make sure the Pi is on and the laptop is connected to the same network. Try signing in from the laptop:

```powershell
ssh lights@shoestring.local
```

If you see **Could not resolve hostname**, check the Pi's network name or [update the `Target` setting](TECHNICAL.md#deployment-settings). If you see **Permission denied**, check that you're using the right login. If you get a Pi prompt, type `exit` to return to the laptop. If you can sign in but the browser controls don't work, [check Web Access](#qlc-web-access-fails-or-shows-the-old-version).

## The Pi rejects the update

- **`Service not found`, `Start qlcplus.service`, or `ExecStart must explicitly open`:** [Check how QLC+ is started](TECHNICAL.md#pi-requirements).
- **Workspace file or permission error:** Check the [file path and permissions](TECHNICAL.md#pi-requirements) on the Pi.
- **`Another operation holds the workspace lock` or `Pi workspace changed`:** Let the other deployment, restart, or save finish. Then try again. Don't delete the lock file.
- **`No space left on device`:** Check which computer reported the error. The Pi keeps one rolling backup; the laptop keeps separate copies in `build/`. Keep any backups you still need before freeing space.

## QLC+ Web Access fails or shows the old version

1. If deployment reported success, refresh the browser tab with the light controls. Check that you saved the changed `Aladdin.qxw` on the laptop, then check for the specific change you made.
2. If the script says **Web Access is unavailable or denied** or **could not accept the project reload**, [check Web Access and its login](TECHNICAL.md#web-access).
3. If the script says it restored the startup file but couldn't reload it, the saved file and the running project may be different. Fix Web Access and check the running project in the browser before using the lights.

## QLC+ opens, but the lights don't respond

On the Pi, check that the USB lighting adapter is plugged in. In QLC+'s **Inputs/Outputs** tab, make sure **Universe 1** has exactly one **DMX USB** output and that it's the working adapter. Save the Pi workspace after fixing this, then run the laptop deployment again.

## The laptop doesn't control the lights

1. Make sure you ran `./deploy-development.ps1`, not `./deploy-production.ps1`. Keep the Pi's cues stopped while testing.
2. Follow [Connect the laptop to the lights](UPDATE-THE-SHOW.md#connect-the-laptop-to-the-lights) and match both the Pi address and the Art-Net universe printed by the script.
3. If the address is missing or wrong, see [how to find and set the Pi's address](TECHNICAL.md#art-net-and-dmx).

## Undo says there's no backup, or I need an older version

Undo won't change anything if the Pi can't read the backup. See [Put an older version back into production](RECOVERY.md#put-an-older-version-back-into-production).

## QLC+ is frozen

If refreshing the browser doesn't help and QLC+ itself isn't responding, see [how to restart it](TECHNICAL.md#service-restarts). A restart makes the lights go out, so wait until it's safe to interrupt them.
