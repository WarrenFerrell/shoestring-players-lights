# Restore a working show

[Wiki home](README.md) · [Edit, test, and run the show](UPDATE-THE-SHOW.md) · [Troubleshooting](TROUBLESHOOTING.md)

Restoring or sending a copy stops running cues. Wait until it's safe to interrupt the lights.

## Keep a working copy before an update

Before editing, copy the last version you have tested and label it with the date. If you're not sure the laptop has that version, you can get a copy of the Pi's saved show without changing what's running. From PowerShell in the project folder, run:

```powershell
./deploy-production.ps1 -PrepareOnly
```

In the `Build artifacts:` folder printed by the script, look for `pi-backup.qxw`. Open it in QLC+ to check that it's the version you want, then keep a copy somewhere the next operator can find it. Don't use `configured.qxw` for this: that's the newly prepared file.

**Keep the backup from before your first test deploy.** The Pi only keeps the version that was on it just before the most recent install. If you send changes in development and then production, Undo can bring back the development version, not the last show you ran in production.

## Undo the last install

If you want the version that was on the Pi immediately before the last install, open PowerShell in the project folder and run:

```powershell
./revert-to-backup.ps1
```

Confirm when asked, wait for `Startup workspace restored`, then refresh the Pi's controls and check the version. Your edits on the laptop aren't changed. Running Undo again won't go back another step. If you need the show to run in production and the previous version was a test deploy, use the steps below.

## Put an older version back into production

1. On the laptop, find the known-good copy or look in `build/` for the `pi-backup.qxw` saved before the unwanted changes. Open it in QLC+ and check that it's the version you want.
2. Save a separate copy of your current laptop edits first if you want to keep them. Then use **Save As** in QLC+ to save the older show as `Aladdin.qxw` in the project folder.
3. Run the [production deployment](UPDATE-THE-SHOW.md#production-mode-run-the-show-from-the-pi) and check a cue using the Pi's browser controls when it's safe.

If a script says the file was restored but couldn't be loaded, the browser may still be showing a different project. See [Web Access troubleshooting](TROUBLESHOOTING.md#qlc-web-access-fails-or-shows-the-old-version) before relying on the controls.
