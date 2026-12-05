#Requires -Version 7.0
[CmdletBinding()]
param(
    [switch] $PrepareOnly,
    [string] $PiWorkspace,
    [string] $Output
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'qlc_deploy/Deploy.psm1') -Force
Invoke-QlcDeploy -Mode development @PSBoundParameters
