# Accept only one encoded track request. No evaluation of URI as code.
$ErrorActionPreference = 'Stop'
$log = Join-Path $PSScriptRoot 'last-result.txt'
$launcher = Join-Path $PSScriptRoot 'Deezer-Launcher-v4.ps1'
$mutex = $null
$locked = $false
try {
    if ($args.Count -ne 1 -or $args[0] -isnot [string]) { throw 'Expected exactly one URI.' }
    if ($args[0] -cnotmatch '^deezer-chat-play://play/([A-Za-z0-9_-]{1,2048})/?$') { throw 'Invalid URI.' }
    $encoded = $Matches[1].Replace('-', '+').Replace('_', '/')
    if ($encoded.Length % 4 -eq 1) { throw 'Invalid payload length.' }
    $encoded = $encoded.PadRight($encoded.Length + ((4 - $encoded.Length % 4) % 4), '=')
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $data = $utf8.GetString([Convert]::FromBase64String($encoded)) | ConvertFrom-Json
    if ($data -isnot [pscustomobject] -or @($data.PSObject.Properties).Count -ne 2) { throw 'Invalid track payload.' }
    foreach ($value in @($data.artist, $data.title)) {
        if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value) -or $value.Length -gt 300 -or $value -match '[\x00-\x1F\x7F]') { throw 'Invalid track metadata.' }
    }
    $mutex = [System.Threading.Mutex]::new($false, 'Local\DeezerChatPlayPrototype1')
    try { $locked = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { Write-Host 'Another playback request is running.'; return }
    "Started: $(Get-Date -Format o)" | Set-Content -LiteralPath $log -Encoding UTF8
    & $launcher -Artist $data.artist -Title $data.title *>&1 | Out-String -Stream | ForEach-Object {
        Add-Content -LiteralPath $log -Value $_ -Encoding UTF8
        Write-Host $_
    }
    'SUCCESS' | Add-Content -LiteralPath $log -Encoding UTF8
} catch {
    $msg = 'ERROR: ' + $_.Exception.Message
    $msg | Add-Content -LiteralPath $log -Encoding UTF8
    Write-Host $msg
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
