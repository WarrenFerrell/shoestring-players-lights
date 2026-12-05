# Shoestring Players lights

The laptop is where you edit the show. The Raspberry Pi (the small computer connected to the lights) runs it. If you're taking over for the first time, start with the [lighting wiki](docs/wiki/README.md).

**Only send changes when no one is using the lights.** Loading a show stops any cues that are running. Before you edit, [keep a copy of the working show](docs/wiki/RECOVERY.md#keep-a-working-copy-before-an-update).

1. Make sure the Pi is on and the laptop is on the same network.
2. On the laptop, open [Aladdin.qxw](Aladdin.qxw) in QLC+. Edit it and press **Ctrl+S** to save.
3. In Windows File Explorer, open the folder containing `Aladdin.qxw` and `deploy-development.ps1`. Click the address bar, type `pwsh`, and press **Enter**. Run the commands below in that window.

## 1. Development mode — test from the laptop

```powershell
./deploy-development.ps1
```

Wait for `Startup workspace installed`. Leave the Pi's cues stopped and test your change from QLC+ on the laptop. For the first test on a laptop, follow [Connect the laptop to the lights](docs/wiki/UPDATE-THE-SHOW.md#connect-the-laptop-to-the-lights).

## 2. Production mode — let the Pi run the show

When you're happy with the test, stop the laptop's cues and run:

```powershell
./deploy-production.ps1
```

Wait for `Startup workspace installed`. Refresh the Pi's [light controls](http://shoestring.local:9999/) and test a cue there when it's safe. The laptop does not need to stay on for the show.

[Restore a working show](docs/wiki/RECOVERY.md) · [Fix a problem](docs/wiki/TROUBLESHOOTING.md) · [Wiki home](docs/wiki/README.md)
