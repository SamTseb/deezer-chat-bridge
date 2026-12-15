[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'Install.ps1') -Remove
& (Join-Path $PSScriptRoot 'Create-Shortcut.ps1') -Remove
Write-Host 'Remove the browser extension separately. Installed scripts and local logs are retained for review.'
