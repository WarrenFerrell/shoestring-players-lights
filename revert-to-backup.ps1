#Requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'qlc_deploy/Deploy.psm1') -Force
Restore-QlcBackup @PSBoundParameters
