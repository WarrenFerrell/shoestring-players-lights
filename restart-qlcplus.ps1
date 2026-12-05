#Requires -Version 7.0
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'qlc_deploy/Deploy.psm1') -Force
Restart-QlcService
