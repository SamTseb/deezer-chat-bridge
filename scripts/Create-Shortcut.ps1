[CmdletBinding()]
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$exe = Join-Path $env:LOCALAPPDATA 'Programs\deezer-desktop\Deezer.exe'
$path = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Deezer CDP.lnk'
$arguments = '--remote-debugging-port=9222 --remote-debugging-address=127.0.0.1'
$shell = New-Object -ComObject WScript.Shell
if (Test-Path -LiteralPath $path) {
    $existing = $shell.CreateShortcut($path)
    if ($existing.TargetPath -ne $exe -or $existing.Arguments -ne $arguments) {
        throw 'A different shortcut already exists. No changes made.'
    }
    if ($Remove) { Remove-Item -LiteralPath $path; Write-Host 'Shortcut removed.' }
    else { Write-Host 'Shortcut already exists.' }
    return
}
if ($Remove) { return }
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Deezer executable not found.' }
$shortcut = $shell.CreateShortcut($path)
$shortcut.TargetPath = $exe
$shortcut.Arguments = $arguments
$shortcut.WorkingDirectory = Split-Path $exe
$shortcut.IconLocation = "$exe,0"
$shortcut.Description = 'Deezer Desktop with Chat Bridge integration'
$shortcut.Save()
Write-Host "Created shortcut: $path"
