function Get-DeploymentTool {
    param([string] $Name)

    $application = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $application) {
        throw "Required command '$Name' was not found on PATH."
    }
    return $application.Source
}

function Get-WorkspacePath {
    param([string] $Path)

    $file = Get-Item -LiteralPath $Path
    if ($file -isnot [IO.FileInfo]) {
        throw "Not a workspace file: $Path"
    }
    return $file.FullName
}

function Get-QlcSettings {
    $settings = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'Settings.psd1')
    if ($settings.Target -cnotmatch '\A[A-Za-z0-9_.-]+@[A-Za-z0-9][A-Za-z0-9_.-]*\z') {
        throw 'Target in Settings.psd1 must be user@hostname or user@IPv4.'
    }
    if ($settings.Service -cnotmatch '\A[A-Za-z0-9_@.][A-Za-z0-9_@.-]*\z') {
        throw 'Invalid Service in Settings.psd1.'
    }
    if ($settings.RemoteWorkspace -cnotmatch '\A/[A-Za-z0-9_./-]+\.qxw\z' -or
        ($settings.RemoteWorkspace -split '/') -contains '..') {
        throw 'RemoteWorkspace in Settings.psd1 must be an absolute .qxw path without spaces or special characters.'
    }
    if ($settings.WebPort -isnot [int] -or $settings.WebPort -lt 1 -or $settings.WebPort -gt 65535) {
        throw 'WebPort in Settings.psd1 must be an integer from 1 to 65535.'
    }
    return $settings
}

function Get-PiHelperScript {
    return [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'pi-deploy.sh')).Replace("`r`n", "`n")
}

function Get-PiHelperPayload {
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((Get-PiHelperScript)))
}

function Invoke-PiHelper {
    param(
        [string] $Ssh,
        [string] $Target,
        [string] $Payload,
        [string[]] $PiArguments
    )

    # SSH passes a command to the remote login shell. Only join validated
    # shell-safe tokens; the script itself is transported as base64.
    foreach ($argument in $PiArguments) {
        if ($argument -cnotmatch '\A[A-Za-z0-9_@./-]+\z') {
            throw 'Invalid argument for the Pi helper.'
        }
    }
    $command = "printf '%s' '$Payload' | base64 -d | bash -s -- $($PiArguments -join ' ')"
    & $Ssh -- $Target $command
    if ($LASTEXITCODE -ne 0) {
        throw "Pi $($PiArguments[0]) over SSH to $Target failed (exit $LASTEXITCODE)."
    }
}

function Invoke-QlcDeploy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [ValidateSet('development', 'production')] [string] $Mode,
        [switch] $PrepareOnly,
        [string] $PiWorkspace,
        [string] $Output
    )

    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    $settings = Get-QlcSettings
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $workspace = $settings.Workspace
    $target = $settings.Target
    $service = $settings.Service
    $remoteWorkspace = $settings.RemoteWorkspace
    $artNetInterface = $settings.ArtNetInterface
    $artNetUniverse = $settings.ArtNetUniverse
    $webPort = $settings.WebPort
    if (-not $workspace) {
        throw 'Set Workspace in Settings.psd1 to the laptop workspace path.'
    }
    if ($Mode -eq 'development' -and ($artNetUniverse -isnot [int] -or $artNetUniverse -lt 0 -or $artNetUniverse -gt 32767)) {
        throw 'ArtNetUniverse in Settings.psd1 must be an integer from 0 to 32767.'
    }
    if ($PiWorkspace -and -not $PrepareOnly) {
        throw '-PiWorkspace is only for offline -PrepareOnly.'
    }
    if ($Mode -eq 'development' -and $PiWorkspace -and -not $artNetInterface) {
        throw 'Set ArtNetInterface in Settings.psd1 to the Pi IPv4 address for offline development.'
    }

    if (-not [IO.Path]::IsPathFullyQualified($workspace)) {
        $workspace = Join-Path $repoRoot $workspace
    }
    $workspacePath = Get-WorkspacePath $workspace
    if ($Output) {
        $provider = $null
        $drive = $null
        $outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $Output, [ref] $provider, [ref] $drive)
        if ($provider.Name -ne 'FileSystem') {
            throw '-Output must be a filesystem path.'
        }
    }

    $python = Get-DeploymentTool 'python'
    if ($PiWorkspace) {
        $savedPath = Get-WorkspacePath $PiWorkspace
    } else {
        $ssh = Get-DeploymentTool 'ssh'
        if (-not $PrepareOnly) {
            $scp = Get-DeploymentTool 'scp'
        }
        $scope = if ($settings.UserService) { 'user' } else { 'system' }
        $piOptions = @($remoteWorkspace, $service, $scope)
        $payload = Get-PiHelperPayload
        Write-Host 'Checking Pi service and reading its saved USB mapping...'
        $reply = Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments (@('inspect') + $piOptions)
        $info = ConvertFrom-Json -InputObject ($reply -join "`n")
        $savedBytes = [Convert]::FromBase64String($info.workspace)
        $stream = [IO.MemoryStream]::new($savedBytes, $false)
        try {
            $previousHash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
        } finally {
            $stream.Dispose()
        }
        if ($previousHash -cne $info.sha256) {
            throw 'Saved Pi workspace checksum mismatch.'
        }
        if ($Mode -eq 'development' -and -not $artNetInterface) {
            $artNetInterface = $info.interface
        }
    }

    $token = [guid]::NewGuid().ToString('N')
    $timestamp = [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss'Z'", [Globalization.CultureInfo]::InvariantCulture)
    $buildRoot = Join-Path $repoRoot 'build'
    $buildPath = Join-Path $buildRoot "$timestamp-$Mode-$token"
    $null = [IO.Directory]::CreateDirectory($buildPath)
    Write-Host "Build artifacts: $buildPath"
    if (-not $PiWorkspace) {
        $savedPath = Join-Path $buildPath 'pi-backup.qxw'
        $partialPath = "$savedPath.partial"
        try {
            [IO.File]::WriteAllBytes($partialPath, $savedBytes)
            [IO.File]::Move($partialPath, $savedPath)
        } finally {
            if ([IO.File]::Exists($partialPath)) {
                Remove-Item -LiteralPath $partialPath -ErrorAction SilentlyContinue
            }
        }
    }
    if ($Mode -eq 'development' -and -not $artNetInterface) {
        if ($info.ipv4_candidates) {
            $addresses = $info.ipv4_candidates -join ', '
            throw "Could not choose an Art-Net address from the Pi's IPv4 addresses ($addresses). Set ArtNetInterface in Settings.psd1 to the address on the Art-Net network."
        }
        throw 'No Art-Net IPv4 address was detected on the Pi. Set ArtNetInterface in Settings.psd1 to the Pi IPv4 address on the Art-Net network.'
    }

    $configuredPath = Join-Path $buildPath 'configured.qxw'
    $xmlArguments = @("--mode=$Mode", "--workspace=$workspacePath", "--pi-workspace=$savedPath",
        "--output=$configuredPath")
    if ($Mode -eq 'development') {
        $xmlArguments += @("--artnet-interface=$artNetInterface", "--artnet-universe=$artNetUniverse")
    }
    if ($Output) {
        $xmlArguments += "--copy-to=$outputPath"
    }
    & $python -B (Join-Path $PSScriptRoot 'workspace.py') @xmlArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Could not prepare workspace XML (exit $LASTEXITCODE)."
    }
    Write-Host "Configured workspace: $configuredPath"
    if ($Output) {
        Write-Host "Configured copy: $outputPath"
    }
    if ($PrepareOnly) {
        Write-Host 'Prepared only; nothing uploaded or restarted.'
        return
    }

    $remoteParent = $remoteWorkspace.Substring(0, $remoteWorkspace.LastIndexOf('/'))
    $stage = "$remoteParent/.qlc-deploy-$token.qxw"
    $newHash = (Get-FileHash -LiteralPath $configuredPath -Algorithm SHA256).Hash.ToLowerInvariant()
    try {
        Write-Host "Uploading $Mode workspace..."
        Push-Location -LiteralPath $buildPath
        try {
            # A relative filename avoids SCP interpreting a Windows drive letter as a hostname.
            & $scp -- 'configured.qxw' "${target}:$stage"
            if ($LASTEXITCODE -ne 0) {
                throw "Workspace upload to $target failed (exit $LASTEXITCODE)."
            }
        } finally {
            Pop-Location
        }
        $installArguments = @('install') + $piOptions + @($token, $previousHash, $newHash, "$webPort")
        Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments $installArguments
        if ($Mode -eq 'development') {
            Write-Host "Laptop: Universe 1 Art-Net output -> $artNetInterface, Art-Net universe $artNetUniverse. Keep Pi cues stopped when testing."
        }
    } finally {
        try {
            $cleanupArguments = @('cleanup') + $piOptions + @($token)
            Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments $cleanupArguments
        } catch {
            Write-Warning "Could not clean up remote staging files: $($_.Exception.Message)"
        }
    }
}

function Restore-QlcBackup {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Restore')]
    param(
        [Parameter(ParameterSetName = 'List', Mandatory)] [switch] $List,
        [Parameter(ParameterSetName = 'Restore')]
        [ValidatePattern('\A[A-Za-z0-9_.-]+\z')] [string] $Backup
    )

    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    $settings = Get-QlcSettings
    $target = $settings.Target
    $workspace = $settings.RemoteWorkspace
    $scope = if ($settings.UserService) { 'user' } else { 'system' }
    $piOptions = @($workspace, $settings.Service, $scope)
    if ($List) {
        $ssh = Get-DeploymentTool 'ssh'
        $payload = Get-PiHelperPayload
        $backups = Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments (@('list') + $piOptions)
        if ($backups) { $backups } else { Write-Host 'No readable Pi backups.' }
        return
    }

    $selection = if ($Backup) { $Backup } else { 'the latest Pi backup' }
    if (-not $PSCmdlet.ShouldProcess("${target}:$workspace", "Restore $selection and reload QLC+ (clears running cues)")) {
        return
    }

    $ssh = Get-DeploymentTool 'ssh'
    $payload = Get-PiHelperPayload
    $token = [guid]::NewGuid().ToString('N')
    try {
        $arguments = @('restore') + $piOptions + @($token, "$($settings.WebPort)")
        if ($Backup) { $arguments += $Backup }
        Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments $arguments
    } finally {
        try {
            $cleanupArguments = @('cleanup') + $piOptions + @($token)
            Invoke-PiHelper -Ssh $ssh -Target $target -Payload $payload -PiArguments $cleanupArguments
        } catch {
            Write-Warning "Could not clean up remote staging files: $($_.Exception.Message)"
        }
    }
}

function Install-QlcBackupCleanup {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $ErrorActionPreference = 'Stop'
    $PSNativeCommandUseErrorActionPreference = $false
    $settings = Get-QlcSettings
    $target = $settings.Target
    $user = ($target -split '@', 2)[0]
    if ($user -cnotmatch '\A[A-Za-z_][A-Za-z0-9_-]*\z') {
        throw 'The SSH username in Target must be a systemd-compatible username to install boot cleanup.'
    }

    $value = $settings.BackupDeleteBeforeUtc
    $invalidDate = 'BackupDeleteBeforeUtc in Settings.psd1 must be a UTC date in YYYY-MM-DD format or blank.'
    if ($null -ne $value -and $value -isnot [string]) {
        throw $invalidDate
    }
    if ($value) {
        $parsed = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($value, 'yyyy-MM-dd',
                [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref] $parsed)) {
            throw $invalidDate
        }
        $rule = 'date'
        $description = "before $value UTC"
    } else {
        $value = $settings.BackupRetentionDays
        if ($value -isnot [int] -or $value -lt 1 -or $value -gt 999999) {
            throw 'BackupRetentionDays in Settings.psd1 must be an integer from 1 to 999999.'
        }
        $rule = 'age'
        $description = "more than $value days old"
    }
    if (-not $PSCmdlet.ShouldProcess($target, "Install Pi boot cleanup for backups $description")) {
        return
    }

    $ssh = Get-DeploymentTool 'ssh'
    $scp = Get-DeploymentTool 'scp'
    $workspace = $settings.RemoteWorkspace
    $directory = $workspace.Substring(0, $workspace.LastIndexOf('/'))
    if (-not $directory) { $directory = '/' }
    $scope = if ($settings.UserService) { 'user' } else { 'system' }
    $unit = 'qlc-deploy-backup-cleanup.service'
    $installedScript = '/usr/local/bin/qlc-deploy-pi-helper'
    $unitContent = @"
[Unit]
Description=Remove expired QLC+ deployment backups
After=time-sync.target
RequiresMountsFor=$directory

[Service]
Type=oneshot
User=$user
ExecStart=/bin/bash $installedScript prune $workspace $($settings.Service) $scope $rule $value

[Install]
WantedBy=multi-user.target
"@
    $token = [guid]::NewGuid().ToString('N')
    $stageScript = ".qlc-backup-cleanup-$token.sh"
    $stageUnit = ".qlc-backup-cleanup-$token.service"
    $tempPath = Join-Path ([IO.Path]::GetTempPath()) "qlc-backup-cleanup-$token"
    $null = [IO.Directory]::CreateDirectory($tempPath)
    try {
        [IO.File]::WriteAllText((Join-Path $tempPath $stageScript), (Get-PiHelperScript))
        [IO.File]::WriteAllText((Join-Path $tempPath $stageUnit), ($unitContent.Replace("`r`n", "`n") + "`n"))
        Push-Location -LiteralPath $tempPath
        try {
            & $scp -- $stageScript $stageUnit "${target}:./"
            if ($LASTEXITCODE -ne 0) {
                throw "Could not upload the Pi boot cleanup files (exit $LASTEXITCODE)."
            }
        } finally {
            Pop-Location
        }
        # Install root-owned files; systemd runs the helper as the workspace user, not as root.
        $command = "sudo install -o root -g root -m 0755 -- '$stageScript' '$installedScript' && " +
            "sudo install -o root -g root -m 0644 -- '$stageUnit' '/etc/systemd/system/$unit' && " +
            "sudo systemctl daemon-reload && sudo systemctl enable '$unit'"
        & $ssh -t -- $target $command
        if ($LASTEXITCODE -ne 0) {
            throw "Could not install Pi boot cleanup (exit $LASTEXITCODE)."
        }
        Write-Host "Enabled $unit. Cleanup will run on the next Pi boot."
    } finally {
        try {
            & $ssh -- $target "rm -f -- '$stageScript' '$stageUnit'"
            if ($LASTEXITCODE -ne 0) {
                Write-Warning 'Could not remove temporary boot cleanup files from the Pi.'
            }
        } catch {
            Write-Warning "Could not remove temporary boot cleanup files from the Pi: $($_.Exception.Message)"
        } finally {
            Remove-Item -LiteralPath $tempPath -Recurse -Force
        }
    }
}

Export-ModuleMember -Function Invoke-QlcDeploy, Restore-QlcBackup, Install-QlcBackupCleanup
