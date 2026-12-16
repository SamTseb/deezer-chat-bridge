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
    const plain = s => String(s ?? '').normalize('NFKC').trim().replace(/\s+/g,' ').toLowerCase();
    // Fold accents only on Latin letters. Preserve marks in other scripts.
    const fold = s => s.normalize('NFD')
        .replace(/(\p{Script=Latin})\p{M}+/gu,'$1').normalize('NFC')
        .replace(/[’‘ʼ]/gu,"'")
        .replace(/([aeiou])'(?=\s|$)/giu,'$1');
    const norm = s => fold(plain(s));
    const visible = el => !!el && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden';
    if (!['https://www.deezer.com','https://deezer.com'].includes(location.origin)) return {error:'Unexpected origin'};
    const input = [...document.querySelectorAll('input[data-testid="search_field"]')].find(visible);
    const cards = [...document.querySelectorAll('[data-testid="top_result_clickable_area"]')].filter(visible);
    const text = el => norm(el?.innerText || el?.textContent);
    // Allow attribution suffixes, never arbitrary versions or title prefixes.
    const titleMatches = value => {
        const actual = norm(value), wanted = norm(e.title);
        const radio = s => s.replace(/\s*(?:\(\s*radio edit\s*\)|\[\s*radio edit\s*\]|[-–—:]\s*radio edit|\s+radio edit)$/, ' (radio edit)');
        return radio(actual) === radio(wanted) || (actual.startsWith(wanted) &&
            /^\s*[(\[](?:from |feat\.? |featuring )[^\])]+[)\]]$/u.test(actual.slice(wanted.length)));
    };
    const artistMatches = value => {
        const actual = norm(value), wanted = norm(e.artist);
        const primary = actual.split(/,\s*| feat\.? | featuring /u)[0];
        return actual === wanted || primary === wanted ||
            (wanted === 'in-grid' && /^(?:in grid|ingrid|in‑grid|in–grid)$/.test(primary)) ||
            (wanted === 'psy' && primary === '싸이 (psy)') ||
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
    const path = location.pathname || '';
    const queryMatch = !!input && plain(input.value) === plain(e.query);
    const mastSelector = '.masthead,[data-testid="masthead"],[role="masthead"]';
    const catalogSelector = '.catalog-content,[data-testid="catalog-content"],[role="catalog-content"],.naboo-catalog';
    const heading = e.browse && [...document.querySelectorAll('.catalog-content .masthead h2,h1,h2,[role="heading"]')]
        .find(el => visible(el) && titleMatches(text(el)) && el.closest(mastSelector));
    const mast = heading && heading.closest(mastSelector);
    const catalog = heading && (heading.closest(catalogSelector) || heading.closest('section')?.parentElement);
    const onAlbum = !!catalog || (/\/album\/\d+\/?$/.test(path) && e.browse);
    const onSearch = /\/search\//.test(path) && e.browse;
    if (!exact.length && (albumFirst || onAlbum || onSearch)) {
        const selector = '[data-testid="track_item"],[data-testid="track_row"],[role="row"],[role="option"],li,tr,.datagrid-row,[data-testid="tracklist_row"],[data-testid="track"]';
        for (const el of document.querySelectorAll('a[href*="/track/"],[data-testid="track_title"],[data-testid="track_name"],.cell-title .ellipsis,[data-testid="track_title_link"]')) {
            if (!visible(el) || !titleMatches(text(el))) continue;
            const row = el.closest(selector);
            if (!row || cards.some(c => c.contains(row) || row.contains(c))) continue;
            if ([...row.querySelectorAll('a[href*="/track/"],[data-testid="track_title"],[data-testid="track_name"],.cell-title .ellipsis,[data-testid="track_title_link"]')]
                .some(other => visible(other) && text(other) && !titleMatches(text(other)))) continue;
            const artists = [...row.querySelectorAll('a[href*="/artist/"],[data-testid="artist_name"]')].filter(visible);
            if (artists.length && artistMatches(text(artists[0]))) rows.add(row);
        }
    }
    const grid = '.datagrid-row,.row,[data-testid="row"],[role="row"],tr,[data-testid="track_item"],[data-testid="track_row"],[data-testid="tracklist_row"]';
    const gridRows = onAlbum || onSearch || (queryMatch && !exact.length) ? [...(catalog || document).querySelectorAll(grid)].filter(visible) : [];
    // Desktop can keep /us/ and render a div-based list without row roles.
    if (catalog) {
        for (const el of catalog.querySelectorAll('p,span,a,div,h2,h3,h4,strong,button')) {
            if (el.childElementCount || !visible(el) || !titleMatches(text(el)) || el.closest(mastSelector)) continue;
            for (let row=el.parentElement; row && row!==catalog; row=row.parentElement) {
                if (row.querySelector(mastSelector)) break;
                const times = text(row).match(/\b\d{1,2}:\d\d\b/g) || [];
                if (times.length > 1) break;
                if (times.length && row.querySelector('button,[role="button"]')) {
                    if (!gridRows.some(r => r===row || r.contains(row) || row.contains(r))) gridRows.push(row);
                    break;
                }
            }
        }
    }
    const desktop = new Map();
    const namedButtons = new Map();
    // Try each separator: either the title or the artist can contain " by ".
    const playCredit = label => {
        if (!label.startsWith('play ')) return false;
        for (let i=label.indexOf(' by ',5); i>=0; i=label.indexOf(' by ',i+1)) {
            if (titleMatches(label.slice(5,i)) && artistMatches(label.slice(i+4))) return true;
        }
        return false;
    };
    const single = !!mast && /\b1 track\b/.test(text(mast)) &&
        [...mast.querySelectorAll('a,span,p')].some(a => visible(a) && artistMatches(text(a)));
    for (const row of gridRows) {
        const labels = [...row.querySelectorAll('h2.title,h2[data-testid="title"],h2[role="title"]')].filter(el => el.tagName === 'H2' && visible(el));
        if (labels.length && (labels.length !== 1 || !titleMatches(text(labels[0])))) {
            rows.delete(row);
            continue;
        }
        const named = [...row.querySelectorAll('button[aria-label],[role="button"][aria-label]')]
            .map(b => [b,norm(b.getAttribute?.('aria-label'))])
            .filter(([,label]) => label.startsWith('play ') && label.includes(' by '));
        if (named.length) {
            rows.delete(row);
            if (named.length === 1 && playCredit(named[0][1])) {
                const [control,credit] = named[0];
                rows.add(row);
                desktop.set(row,credit);
                namedButtons.set(row,control);
            }
            continue;
        }
        const cells = [...row.querySelectorAll('span,a,[role="gridcell"],td,div,p,h2,h3,h4,strong,button')].filter(visible);
        const title = cells.find(el => titleMatches(text(el)) && !el.closest('a[href*="/album/"],a[href*="/artist/"],.cell-album'));
        const artist = cells.find(el => artistMatches(text(el)) && !el.closest('a[href*="/album/"]'));
        if (title && (artist || single) && (labels.length || /\b\d{1,2}:\d\d\b/.test(text(row)))) {
            rows.add(row);
            if (labels.length && artist) desktop.set(row, [text(labels[0]), text(artist)].join('|'));
        }
    }
    // Multiple releases may have identical visible title and artist. Respect result order.
    const equivalent = rows.size > 1 && desktop.size === rows.size && new Set(desktop.values()).size === 1;
    // Only use the header if the matching release explicitly lists exactly one track.
    const singleHeader = single && catalog && !rows.size && !gridRows.length && !cards.length ? mast : null;
    const card = exact.length === 1 ? exact[0] : !exact.length && (rows.size === 1 || equivalent) ? [...rows][0] : singleHeader;
    const namedButton = namedButtons.get(card);
    const buttons = namedButton ? (visible(namedButton) ? [namedButton] : []) : card ? [...card.querySelectorAll('button[aria-label]')].filter(b =>
        visible(b) && /^(play|слушать|воспроизвести|abspielen|wiedergabe|lecture|reproducir|lejátszás)$/u.test(plain(b.getAttribute('aria-label')))) : [];
    if (!namedButton && !buttons.length && rows.has(card)) {
        for (const b of card.querySelectorAll('button,[role="button"]')) {
            const label = norm(b.getAttribute('aria-label') || b.getAttribute('title'));
            if (visible(b) && (label === 'play' || label === 'play ' + norm(e.title) ||
                (!label && ['play_button_play','track_play'].includes(b.getAttribute('data-testid'))))) buttons.push(b);
        }
    }
    const button = buttons.length === 1 ? buttons[0] : null;
    const media = navigator.mediaSession?.metadata;
    const playing = [...document.querySelectorAll('[data-testid="play_button_pause"]')].some(visible);
    const correctTrack = titleMatches(media?.title) && artistMatches(media?.artist);
    const ready = !!card && !!button && !button.disabled && button.getAttribute('aria-disabled') !== 'true' && (queryMatch || card === singleHeader || (rows.has(card) && (onAlbum || onSearch)));
    const state = {path:location.pathname, pageTitle:document.title, searchField:!!input,
        albumFirst, matchingRows:rows.size, playButtons:buttons.length, queryMatch, focused:document.activeElement === input && !!input,
        topResults:cards.map(el=>String(el.innerText || el.textContent).trim().slice(0,200)),
        exactResult:!!card, ready, track:media?.title ?? null, artist:media?.artist ?? null, correctTrack, playing,
        clicked:false};
    state.retryQuery = fold(e.query);
    state.namedRows = namedButtons.size;
    state.catalog = !!catalog;
    state.single = single;
    state.singleHeader = !!singleHeader;
    state.browse = !!e.browse;
    if (mode === 'hover' && rows.has(card) && !button && (queryMatch || onAlbum || onSearch)) {
        card.scrollIntoView({block:'nearest'});
        const rect = card.getBoundingClientRect();
        const x = Math.round(rect.left + Math.min(24,rect.width/2)), y = Math.round(rect.top + rect.height/2);
        if (card.contains(document.elementFromPoint(x,y))) state.hover = {x,y};
    }
    state.gridRows = gridRows.length;
    if (mode === 'diagnose') {
        // Structure only: never log HTML, URLs, input values or account details.
        const nodes = [...document.querySelectorAll('span,a,div,h1,h2,h3,h4,p,strong,button')].filter(el =>
            visible(el) && !el.childElementCount && titleMatches(text(el))).slice(0,6);
        state.rowInfo = gridRows.filter(row => rows.has(row) || text(row).includes(norm(e.title).split(' (')[0])).slice(0,4).map(row => [...row.querySelectorAll('button,[role="button"]')]
            .map(b => [b.getAttribute('data-testid'),b.getAttribute('aria-label'),b.getAttribute('title')].join('|').slice(0,75)).join(',').slice(0,200));
        state.structure = nodes.map(el => {
            const trail = [];
            for (let i=0; el && i<6; i++,el=el.parentElement) {
                trail.push([el.tagName,'test='+el.getAttribute('data-testid'),'role='+el.getAttribute('role'),
                    'class='+Array.from(el.classList).slice(0,2).join('.')].join(' ').slice(0,110));
            }
            return trail.join(' > ');
        });
    }
    if (mode === 'browse' && queryMatch && albumFirst && !ready) {
        const link = [...document.querySelectorAll('a[href*="/search/"]')].find(a => {
            if (!visible(a) || a.origin !== location.origin || a.target === '_blank') return false;
            const m = a.pathname.match(/\/search\/([^/]+)(?:\/track)?\/?$/);
            try { return m && plain(decodeURIComponent(m[1])) === plain(e.query); } catch { return false; }
        });
        if (link) { link.click(); return {...state,opened:'search'}; }
        const albums = cards.filter(el => {
            const heading = text(el.querySelector('h2, h1, [role="heading"]'));
            const match = text(el).slice(heading.length).trim().match(/^album\s*[•·]\s*(.+)$/);
            return titleMatches(heading) && match && artistMatches(match[1]);
        });
        if (albums.length === 1) {
            const heading = albums[0].querySelector('h2, h1, [role="heading"]');
            if (!heading.closest('button')) {
                heading.click();
                return {...state,opened:'album heading'};
            }
        }
    }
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
    Write-Host "albumFirst=$($state.albumFirst) matchingRows=$($state.matchingRows) playButtons=$($state.playButtons) gridRows=$($state.gridRows) namedRows=$($state.namedRows) catalog=$($state.catalog) browse=$($state.browse) single=$($state.single) header=$($state.singleHeader)"
    foreach ($info in $state.rowInfo) { Write-Host "Row controls: $info" }
    foreach ($line in $state.structure) { Write-Host "Title DOM: $line" }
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
        $searchText = "$Artist $Title"
        if (!$state.ready -and !$state.namedRows -and $state.queryMatch -and $Title -match '\(Radio Edit\)$') {
            Show-State $state
            $state = Get-Ui 'focus'
            if (!$state.focused) { throw 'Search input could not be focused.' }
            $searchText = "$Artist $Title" -replace '\(Radio Edit\)$','Radio Edit'
            $expected = @{ title = $Title; artist = $Artist; query = $searchText } | ConvertTo-Json -Compress
            $null = Invoke-Cdp 'Input.insertText' @{text=$searchText}
            $deadline = (Get-Date).AddSeconds(3)
            do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
        }
        if (!$state.ready -and !$state.namedRows -and !$state.albumFirst -and $state.queryMatch -and
            ![string]::Equals($state.retryQuery, $searchText, [StringComparison]::Ordinal)) {
            Write-Host 'Retrying search with normalized Latin spelling.'
            $searchText = $state.retryQuery
            $state = Get-Ui 'focus'
            if (!$state.focused) { throw 'Search input could not be focused.' }
            $expected = @{ title = $Title; artist = $Artist; query = $searchText } | ConvertTo-Json -Compress
            $null = Invoke-Cdp 'Input.insertText' @{text=$searchText}
            $deadline = (Get-Date).AddSeconds(3)
            do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
        }
        if (!$state.ready -and !$state.namedRows -and $state.albumFirst -and $state.queryMatch) {
            Show-State $state
            $state = Get-Ui 'browse'
            if ($state.opened) {
                Write-Host "Requested navigation: $($state.opened)"
                $expected = @{ title = $Title; artist = $Artist; query = $searchText; browse = $true } | ConvertTo-Json -Compress
                $deadline = (Get-Date).AddSeconds(8)
                do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
            }
        }
        if (!$state.ready -and !$state.namedRows -and $state.focused -and $state.queryMatch) {
            Write-Host 'Submitting query with Enter.'
            Send-Key 'Enter' 13
            $deadline = (Get-Date).AddSeconds(12)
            do { Start-Sleep -Milliseconds 400; $state = Get-Ui } until ($state.ready -or (Get-Date) -ge $deadline)
        }
    }
    if (!$state.ready -and $state.matchingRows -gt 0) {
        $state = Get-Ui 'hover'
        if ($state.hover) {
            $null = Invoke-Cdp 'Input.dispatchMouseEvent' @{type='mouseMoved';x=$state.hover.x;y=$state.hover.y}
            Start-Sleep -Milliseconds 400
            $state = Get-Ui
        }
    }
    if (!$state.ready) { $state = Get-Ui 'diagnose' }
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
