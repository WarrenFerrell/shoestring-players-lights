#Requires -Version 7.0
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Restore')]
param(
    [Parameter(ParameterSetName = 'List', Mandatory)] [switch] $List,
    [Parameter(ParameterSetName = 'Restore')]
    [ValidatePattern('\A[A-Za-z0-9_.-]+\z')] [string] $Backup
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'qlc_deploy/Deploy.psm1') -Force
Restore-QlcBackup @PSBoundParameters
