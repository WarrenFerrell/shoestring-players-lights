# Take over the lighting setup

[Wiki home](README.md) · [Edit, test, and run the show](UPDATE-THE-SHOW.md)

## Find the laptop, the Pi, and the show file

- **Laptop:** Use it to edit the show in QLC+. If the lighting laptop already has a working copy of the project, start there. Otherwise, get a copy of the entire project, not just the show file or one script.
- **Pi:** This is the small computer connected to the lights by a USB lighting adapter. When the Pi runs the show, you use its browser controls, not the laptop's QLC+ app.
- **Show file:** Edit [Aladdin.qxw](../../Aladdin.qxw) in the project folder. Files in `build/` are saved copies, not the file you normally edit.

## Get access before changing anything

1. Make sure the Pi is on. Connect your laptop to the same network and open [the QLC+ controls](http://shoestring.local:9999/) in a browser. If the venue uses a different address, use that instead. Check that you recognize the show and its cue list. You don't need to press a cue or send an update to check access.
2. To send changes later, you'll need access to the Pi as `lights` (the default login). In the project folder, open PowerShell 7: type `pwsh` into the Windows File Explorer address bar and press **Enter**.
3. In PowerShell, check that you can sign in. Type `exit` when the Pi prompt appears to return to the laptop.

   ```powershell
   ssh lights@shoestring.local
   ```

If you're missing a login, use the group's approved password manager or ask whoever manages the venue's equipment. Don't put passwords or SSH keys in this project. If the browser or SSH check fails, see [Troubleshooting](TROUBLESHOOTING.md#the-laptop-cant-reach-the-pi).

## If you're setting up a new laptop

Install **QLC+ 4.14**, **PowerShell 7**, **Python**, and the **Windows OpenSSH Client**. See [Laptop requirements](TECHNICAL.md#laptop-requirements) for versions and command names. Before testing with the lights for the first time, follow [Connect the laptop to the lights](UPDATE-THE-SHOW.md#connect-the-laptop-to-the-lights).

## Before your first update

Find or save a [known-good copy of the show](RECOVERY.md#keep-a-working-copy-before-an-update). The file on the laptop, the saved file on the Pi, and what the Pi is currently running aren't guaranteed to be the same.

For the next handoff, leave a note in the group's shared records with the lighting network name, the browser address, where the Pi and USB adapter are kept, who can grant access, and where the latest tested show copy is saved.
