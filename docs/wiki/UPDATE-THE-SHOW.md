# Edit, test, and run the show

[Wiki home](README.md) · [Restore a working show](RECOVERY.md) · [Troubleshooting](TROUBLESHOOTING.md)

Do updates between runs, not while someone is using the lights. Both development and production send a file to the Pi and stop any cues that are running. If there's no change to send, skip to the [show-day check](#show-day-check).

## Edit the show

1. Keep a [copy of the working version](RECOVERY.md#keep-a-working-copy-before-an-update).
2. Open `Aladdin.qxw` from the project folder in QLC+ on the laptop. Edit it and press **Ctrl+S**.
3. Open that same folder in Windows File Explorer. Type `pwsh` in the address bar and press **Enter**.

## Development mode: test from the laptop

```powershell
./deploy-development.ps1
```

Wait for `Startup workspace installed`. Keep the Pi's cues stopped and test the changed cues from QLC+ on the laptop. If you edit again, save those changes before sending them. Stop the laptop's cues before switching to production.

### Connect the laptop to the lights

1. At the end of a successful development deployment, look for a line starting with `Laptop: Universe 1 Art-Net output`. It gives the Pi's address and the Art-Net universe number.
2. In QLC+ on the laptop, open **Inputs/Outputs**. Set **Universe 1 output** to **Art-Net** and use the Pi address and Art-Net universe from that line (the universe is usually `0`).
3. When it's safe, try a cue from the laptop and check that the real lights respond. If they don't, see [The laptop doesn't control the lights](TROUBLESHOOTING.md#the-laptop-doesnt-control-the-lights).

## Production mode: run the show from the Pi

```powershell
./deploy-production.ps1
```

Wait for `Startup workspace installed`, then open or refresh the [Pi's light controls](http://shoestring.local:9999/). Make sure the new version is there. In production, run cues from the Pi's browser controls. The laptop's QLC+ app does not need to be open.

On the Aladdin controls, check the cue list to see what's active. Tap **NEXT CUE** once when called to advance one cue. **Toggle Blackout** turns blackout on or off; check that it isn't left on when the show needs light.

## Show-day check

1. Make sure the Pi is running the show in production mode. If the last update was in development mode, switch to production before the show. There's no need to send the same file again if the correct version is already running in production.
2. Open the Pi's controls on the device you'll use during the show. Check the cue list and, when safe, test a cue by looking at the stage lights.
3. Leave the lights at the agreed starting cue or standby state. Keep the known-good copy available in case you need it later.
