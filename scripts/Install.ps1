[CmdletBinding()]
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$scheme = 'deezer-chat-play'
$key = "HKCU:\Software\Classes\$scheme"
$merged = "Registry::HKEY_CLASSES_ROOT\$scheme"
$marker = 'DeezerChatPlayPrototype1'
$folder = Join-Path $env:LOCALAPPDATA 'DeezerChatPlay'
$handler = Join-Path $folder 'Handle-Link.ps1'
$launcher = Join-Path $folder 'Deezer-Launcher-v4.ps1'
$log = Join-Path $folder 'last-result.txt'
function Test-OwnedKey {
    if (!(Test-Path -LiteralPath $key)) { return $false }
    return ((Get-ItemProperty -LiteralPath $key -Name 'DeezerChatOwner' -ErrorAction SilentlyContinue).DeezerChatOwner -eq $marker)
}
if ($Remove) {
    if (Test-OwnedKey) { Remove-Item -LiteralPath $key -Recurse -Force; Write-Host 'Protocol removed.' }
    else { Write-Host 'No owned protocol registration found.' }
    Write-Host "Files retained in: $folder"
    return
}
if ((Test-Path -LiteralPath $merged) -or (Test-Path -LiteralPath $key)) {
    throw 'Protocol already registered. No changes made. Use -Remove for an existing installation of this prototype.'
}
$source = Join-Path $PSScriptRoot 'Deezer-Launcher.ps1'
$handlerSource = Join-Path $PSScriptRoot 'Handle-Link.ps1'
if (!(Test-Path -LiteralPath $handlerSource -PathType Leaf)) { throw 'Missing Handle-Link.ps1.' }
if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Create-Shortcut.ps1') -PathType Leaf)) { throw 'Missing Create-Shortcut.ps1.' }
if (!(Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Missing Deezer-Launcher.ps1.' }
if (Test-Path -LiteralPath $folder) { throw "Destination already exists: $folder. Inspect it before reinstalling." }
$ps = Join-Path $PSHOME 'powershell.exe'
if (!(Test-Path -LiteralPath $ps -PathType Leaf)) { throw 'Run this setup in Windows PowerShell 5.1.' }
$createdKey = $false
try {
    New-Item -ItemType Directory -Path $folder | Out-Null
    Copy-Item -LiteralPath $source -Destination $launcher
    Copy-Item -LiteralPath $handlerSource -Destination $handler
    New-Item -Path $key | Out-Null
    $createdKey = $true
    Set-Item -LiteralPath $key -Value 'URL:Deezer Chat Play'
    New-ItemProperty -LiteralPath $key -Name 'URL Protocol' -Value '' -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $key -Name 'DeezerChatOwner' -Value $marker -PropertyType String | Out-Null
    $commandKey = "$key\shell\open\command"
    New-Item -Path $commandKey -Force | Out-Null
    # -File is fixed before the untrusted URI; no -Command, shell interpolation or policy override.
    $command = '"{0}" -NoProfile -WindowStyle Hidden -File "{1}" "%1"' -f $ps, $handler
    Set-Item -LiteralPath $commandKey -Value $command
    & (Join-Path $PSScriptRoot 'Create-Shortcut.ps1')
    Write-Host 'Registered deezer-chat-play for the current Windows user.'
    Write-Host "Handler: $handler"
    Write-Host "Playback script: $launcher"
    Write-Host "Last result: $log"
    Write-Host 'Keep Deezer running with CDP on loopback. Browser approval may be required.'
} catch {
    if ($createdKey) { Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction SilentlyContinue }
    throw
}
