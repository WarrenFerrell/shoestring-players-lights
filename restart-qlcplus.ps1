#Requires -Version 7.0
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$settings = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'qlc_deploy/Settings.psd1')
$target = $settings.Target
$service = $settings.Service
$workspace = $settings.RemoteWorkspace

# These values are passed to the remote shell, so accept only shell-safe tokens.
if ($target -cnotmatch '\A[A-Za-z0-9_.-]+@[A-Za-z0-9][A-Za-z0-9_.-]*\z') {
    throw 'Target in Settings.psd1 must be user@hostname or user@IPv4.'
}
if ($service -cnotmatch '\A[A-Za-z0-9_@.][A-Za-z0-9_@.-]*\z') {
    throw 'Invalid Service in Settings.psd1.'
}
if ($workspace -cnotmatch '\A/[A-Za-z0-9_./-]+\.qxw\z' -or ($workspace -split '/') -contains '..') {
    throw 'RemoteWorkspace in Settings.psd1 must be an absolute .qxw path without spaces or special characters.'
}
if ($settings.PolkitServiceControl -and ($settings.UserService -or $settings.SudoNonInteractive)) {
    throw 'PolkitServiceControl requires UserService and SudoNonInteractive to be false in Settings.psd1.'
}

Write-Host "Restarting $service on $target will cause the lights to go out."
$answer = [string](Read-Host 'Continue? (y/N)')
if ($answer.Trim() -ine 'y') {
    Write-Host 'Restart canceled.'
    return
}

$ssh = Get-Command ssh -CommandType Application | Select-Object -First 1
$sshOptions = @()
$systemctl = 'systemctl'
if ($settings.UserService) {
    $systemctl = 'systemctl --user'
    $control = $systemctl
} elseif ($settings.PolkitServiceControl) {
    $control = 'systemctl --no-ask-password'
} elseif ($settings.SudoNonInteractive) {
    $control = 'sudo -n systemctl'
} else {
    $control = 'sudo systemctl'
    $sshOptions += '-t'
}

# Take the same lock as deployment so we never interrupt a workspace swap.
$command = "flock -n -E 75 '${workspace}.deploy.lock' sh -c '$control restart $service && sleep 3 && $systemctl is-active --quiet $service'"
& $ssh.Source @sshOptions -- $target $command
if ($LASTEXITCODE -eq 75) {
    throw 'A deployment or restart is already in progress. The service was not restarted by this command.'
}
if ($LASTEXITCODE -ne 0) {
    throw "Restart of $service on $target failed or could not be verified (exit $LASTEXITCODE)."
}
Write-Host "$service restarted and is active."
