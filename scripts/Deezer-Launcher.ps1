[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()][string]$Title = 'Bring Me To Life',
    [ValidateNotNullOrEmpty()][string]$Artist = 'Evanescence',
    [scriptblock]$IsCurrent = { $true }
)
# v0.4: UI search and exact top-result title/artist, not track-ID verification.
# Loopback CDP only. No settings changes, cookies, or private API.
$ErrorActionPreference = 'Stop'
$base = 'http://127.0.0.1:9222'
$script:ws = $null
$script:targetId = $null
$script:cdpId = 0
$script:cts = New-Object System.Threading.CancellationTokenSource
$script:cts.CancelAfter(65000)

function Get-DeezerPages {
    $items = Invoke-RestMethod "$base/json/list" -TimeoutSec 5
    foreach ($item in $items) {
        if ($item.type -eq 'page' -and
            $item.url -match '^https://(www\.)?deezer\.com/' -and
            $item.webSocketDebuggerUrl -match '^ws://127\.0\.0\.1:9222/devtools/page/[A-Za-z0-9_-]+$') {
            $item
        }
    }
}
function Connect-Page($page) {
    if ($script:ws -and $script:targetId -eq $page.id -and
        $script:ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) { return }
    if ($script:ws) { $script:ws.Dispose() }
    $script:targetId = $null
    $script:ws = New-Object System.Net.WebSockets.ClientWebSocket
    $null = $script:ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, $script:cts.Token).GetAwaiter().GetResult()
    $script:targetId = $page.id
}
$isActive = $IsCurrent
function Invoke-Cdp([string]$Method, [hashtable]$Params) {
    if (!(& $isActive)) { throw 'Superseded by a newer request.' }
    $script:cdpId++
    $id = $script:cdpId
    $json = @{ id = $id; method = $Method; params = $Params } | ConvertTo-Json -Compress -Depth 15
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $null = $script:ws.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $script:cts.Token).GetAwaiter().GetResult()
    $buffer = New-Object byte[] 16384
    do {
        $stream = New-Object IO.MemoryStream
        try {
            do {
                $part = $script:ws.ReceiveAsync([ArraySegment[byte]]::new($buffer), $script:cts.Token).GetAwaiter().GetResult()
                if ($part.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { throw 'CDP connection closed.' }
                $stream.Write($buffer, 0, $part.Count)
            } until ($part.EndOfMessage)
            $reply = [Text.Encoding]::UTF8.GetString($stream.ToArray()) | ConvertFrom-Json
        } finally { $stream.Dispose() }
    } until ($reply.id -eq $id)
    if ($reply.error) { throw $reply.error.message }
    if ($reply.result.exceptionDetails) { throw $reply.result.exceptionDetails.text }
    $reply.result
}
function Invoke-Js([string]$Expression, [switch]$Gesture) {
    $r = Invoke-Cdp 'Runtime.evaluate' @{ expression = $Expression; returnByValue = $true; awaitPromise = $true; userGesture = [bool]$Gesture }
    $r.result.value
}

$expected = @{ title = $Title; artist = $Artist; query = "$Artist $Title" } | ConvertTo-Json -Compress
$ui = @'
((e, mode) => {
    const norm = s => String(s ?? '').normalize('NFKC').trim().replace(/\s+/g,' ').toLowerCase();
    const visible = el => !!el && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden';
    if (!['https://www.deezer.com','https://deezer.com'].includes(location.origin)) return {error:'Unexpected origin'};
    const input = [...document.querySelectorAll('input[data-testid="search_field"]')].find(visible);
    const cards = [...document.querySelectorAll('[data-testid="top_result_clickable_area"]')].filter(visible);
    const text = el => norm(el?.innerText || el?.textContent);
    // Allow attribution suffixes, never arbitrary versions or title prefixes.
    const titleMatches = value => {
        const actual = norm(value), wanted = norm(e.title);
        return actual === wanted || (actual.startsWith(wanted) &&
            /^\s*[(\[](?:from |feat\.? |featuring )[^\])]+[)\]]$/u.test(actual.slice(wanted.length)));
    };
    const artistMatches = value => {
        const actual = norm(value), wanted = norm(e.artist);
        const primary = actual.split(/,\s*| feat\.? | featuring /u)[0];
        return actual === wanted || primary === wanted ||
            (wanted === 'valorant' && (primary === 'valorant music' || primary.startsWith('valorant music & ')) && norm(e.title) === 'superpower');
    };
    const exact = cards.filter(el => {
        const heading = el.querySelector('h2, h1, [role="heading"]');
        if (!titleMatches(text(heading))) return false;
        const label = text(el);
        if (!label.startsWith(text(heading))) return false;
        const detail = label.slice(text(heading).length).trim();
        const match = /^(?:track|трек|titel|песня|chanson|canción|dal)\s*[•·]\s*(.+)$/u.exec(detail);
        return !!match && artistMatches(match[1]);
    });
    // Never use an album's Play button. Look for an individual track instead.
    const rows = new Set();
    const albumFirst = cards.some(el => {
        const heading = text(el.querySelector('h2, h1, [role="heading"]'));
        return titleMatches(heading) && /^album\s*[•·]/u.test(text(el).slice(heading.length).trim());
    });
    if (!exact.length && albumFirst) {
        const selector = '[data-testid="track_item"],[data-testid="track_row"],[role="row"],[role="option"],li,tr,.datagrid-row';
        for (const el of document.querySelectorAll('a[href*="/track/"],[data-testid="track_title"],[data-testid="track_name"]')) {
            if (!visible(el) || !titleMatches(text(el))) continue;
            const row = el.closest(selector);
            if (!row || cards.some(c => c.contains(row) || row.contains(c))) continue;
            if ([...row.querySelectorAll('a[href*="/track/"],[data-testid="track_title"],[data-testid="track_name"]')]
                .some(other => visible(other) && text(other) && !titleMatches(text(other)))) continue;
            const artists = [...row.querySelectorAll('a[href*="/artist/"],[data-testid="artist_name"]')].filter(visible);
            if (artists.length && artistMatches(text(artists[0]))) rows.add(row);
        }
    }
    const card = exact.length === 1 ? exact[0] : rows.size === 1 ? [...rows][0] : null;
    const buttons = card ? [...card.querySelectorAll('button[aria-label]')].filter(b =>
        visible(b) && /^(play|слушать|воспроизвести|abspielen|wiedergabe|lecture|reproducir|lejátszás)$/u.test(norm(b.getAttribute('aria-label')))) : [];
    const button = buttons.length === 1 ? buttons[0] : null;
    const media = navigator.mediaSession?.metadata;
    const playing = [...document.querySelectorAll('[data-testid="play_button_pause"]')].some(visible);
    const correctTrack = titleMatches(media?.title) && artistMatches(media?.artist);
    const queryMatch = !!input && norm(input.value) === norm(e.query);
    const ready = !!card && !!button && !button.disabled && button.getAttribute('aria-disabled') !== 'true' && queryMatch;
    const state = {path:location.pathname, pageTitle:document.title, searchField:!!input,
        albumFirst, matchingRows:rows.size, playButtons:buttons.length, queryMatch, focused:document.activeElement === input && !!input,
        topResults:cards.map(el=>String(el.innerText || el.textContent).trim().slice(0,200)),
        exactResult:!!card, ready, track:media?.title ?? null, artist:media?.artist ?? null, correctTrack, playing,
        clicked:false};
    if (mode === 'focus' && input) {
        input.focus(); input.select();
        state.focused = document.activeElement === input;
    }
    if (mode === 'play') {
        if (correctTrack && playing) return {...state, alreadyPlaying:true};
        if (!ready) return {...state,error:'Exact search result or Play button unavailable'};
        button.click(); state.clicked = true;
    }
    return state;
})(EXPECTED_JSON, MODE_JSON)
'@
function Get-Ui([string]$Mode = 'inspect') {
    $modeJson = ConvertTo-Json -InputObject $Mode -Compress
    # Replace mode first, then insert the JSON-encoded user text.
    $expression = $ui.Replace('MODE_JSON', $modeJson).Replace('EXPECTED_JSON', $expected)
    $state = Invoke-Js $expression -Gesture
    if ($state.error) { throw $state.error }
    $state
}
function Show-State($state) {
    Write-Host ('path={0}; searchField={1}; queryMatch={2}; focused={3}; exactResult={4}; ready={5}' -f $state.path,$state.searchField,$state.queryMatch,$state.focused,$state.exactResult,$state.ready)
    Write-Host "albumFirst=$($state.albumFirst) matchingRows=$($state.matchingRows) playButtons=$($state.playButtons)"
    foreach ($result in $state.topResults) { Write-Host "Top result: $result" }
}
function Send-Key([string]$Key,[int]$VK) {
    $null = Invoke-Cdp 'Input.dispatchKeyEvent' @{type='rawKeyDown';key=$Key;code=$Key;windowsVirtualKeyCode=$VK}
    $null = Invoke-Cdp 'Input.dispatchKeyEvent' @{type='keyUp';key=$Key;code=$Key;windowsVirtualKeyCode=$VK}
}
try {
    $pages = @(Get-DeezerPages)
    if (!$pages.Count) { throw 'No Deezer page found. Start Deezer with CDP enabled.' }
    $candidates = @()
    foreach ($page in $pages) {
        Connect-Page $page
        $state = Get-Ui
        if ($state.searchField) { $candidates += [pscustomobject]@{page=$page;state=$state} }
    }
    $readyPages = @($candidates | Where-Object {$_.state.ready})
    if ($readyPages.Count -eq 1) { $chosen = $readyPages[0] }
    elseif ($candidates.Count -eq 1) { $chosen = $candidates[0] }
    else { throw 'Could not identify a unique Deezer search UI.' }
    Connect-Page $chosen.page
    $state = Get-Ui
    Write-Host '=== Before search ==='
    Show-State $state
    if (!($state.correctTrack -and $state.playing) -and !$state.ready) {
        $state = Get-Ui 'focus'
        if (!$state.focused) { throw 'Search input could not be focused.' }
        # Replace the selection atomically to avoid losing focus on clear.
        $null = Invoke-Cdp 'Input.insertText' @{text="$Artist $Title"}
        Start-Sleep -Milliseconds 400
        $state = Get-Ui
        Write-Host '=== After text input ==='
        Show-State $state
        if (!$state.queryMatch) { throw 'Search field did not accept the requested query. No play command sent.' }
        $deadline = (Get-Date).AddSeconds(2)
        while (!$state.ready -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 400
            $state = Get-Ui
        }
        if (!$state.ready -and $state.albumFirst -and $state.queryMatch) {
            Show-State $state
            Write-Host 'Album first. Retrying with title first.'
            $state = Get-Ui 'focus'
            if (!$state.focused) { throw 'Search input could not be focused.' }
            $expected = @{ title = $Title; artist = $Artist; query = "$Title $Artist" } | ConvertTo-Json -Compress
            $null = Invoke-Cdp 'Input.insertText' @{text="$Title $Artist"}
            $deadline = (Get-Date).AddSeconds(3)
            do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
        }
        if (!$state.ready -and $state.focused -and $state.queryMatch) {
            Write-Host 'Submitting query with Enter.'
            Send-Key 'Enter' 13
            $deadline = (Get-Date).AddSeconds(12)
            do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
        }
    }
    Write-Host '=== Search result ==='
    Show-State $state
    if (!($state.correctTrack -and $state.playing) -and !$state.ready) { throw 'No unique playable track found. No play command sent.' }
    $action = Get-Ui 'play'
    $deadline = (Get-Date).AddSeconds(12)
    do {
        Start-Sleep -Milliseconds 400
        $state = Get-Ui
    } until (($state.correctTrack -and $state.playing) -or (Get-Date) -ge $deadline)
    Write-Host '=== Playback result ==='
    [pscustomobject]@{clicked=$action.clicked;alreadyPlaying=[bool]$action.alreadyPlaying;track=$state.track;artist=$state.artist;correctTrack=$state.correctTrack;playing=$state.playing;trackIdVerified=$false} | Format-List
    if (!$state.correctTrack -or !$state.playing) { throw 'Playback could not be verified.' }
} finally {
    if ($script:ws) { $script:ws.Dispose() }
    $script:cts.Dispose()
}
