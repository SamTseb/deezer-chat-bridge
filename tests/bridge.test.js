const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../extension/bridge.js'), 'utf8');
const encode = value => Buffer.from(JSON.stringify(value), 'utf8').toString('base64url');
const payload = encode({artist: 'Evanescence', title: 'Bring Me To Life'});
const prefix = 'https://www.deezer.com/track/80274512#deezer-chat-play=';
function runClick(href, overrides = {}) {
  let click, launched, prevented = false;
  vm.runInNewContext(source, {
    URL, TextDecoder, Uint8Array, atob, location: {hostname: 'chatgpt.com'},
    window: {
      addEventListener(type, cb) { if (type === 'click') click = cb; },
      location: {assign(url) { launched = url; }}
    }
  });
  click({isTrusted: true, button: 0, ctrlKey: false, metaKey: false, altKey: false, shiftKey: false,
    composedPath: () => [{tagName: 'A', href}],
    preventDefault() { prevented = true; }, stopImmediatePropagation() {}, ...overrides});
  return {launched, prevented};
}
test('launches marked track URL', () => {
  assert.deepEqual(runClick(prefix + payload), {launched:'deezer-chat-play://play/' + payload, prevented:true});
});
test('supports locale and Unicode metadata', () => {
  const p = encode({artist: 'Артист', title: 'Песня'});
  assert.equal(runClick('https://deezer.com/de/track/42#deezer-chat-play=' + p).launched, 'deezer-chat-play://play/' + p);
});
for (const [label, url, overrides] of [
  ['plain Deezer link', 'https://www.deezer.com/track/80274512'],
  ['lookalike host', 'https://deezer.com.example.org/track/42#deezer-chat-play=' + payload],
  ['HTTP', prefix.replace('https:', 'http:') + payload],
  ['album path', prefix.replace('/track/', '/album/') + payload],
  ['malformed payload', prefix + 'a'],
  ['extra property', prefix + encode({artist:'A', title:'T', command:'bad'})],
  ['control characters', prefix + encode({artist:'A', title:'T\n'})],
  ['modified click', prefix + payload, {ctrlKey:true}],
  ['synthetic click', prefix + payload, {isTrusted:false}],
  ['empty title', prefix + encode({artist:'A', title:''})],
  ['URL credentials', prefix.replace('www.deezer.com','x@www.deezer.com') + payload]
]) {
  test('ignores ' + label, () => assert.deepEqual(runClick(url, overrides), {launched:undefined, prevented:false}));
}

const launcher = fs.readFileSync(path.join(__dirname, '../scripts/Deezer-Launcher.ps1'), 'utf8');
const ui = launcher.match(/\$ui = @'\r?\n([\s\S]*?)\r?\n'@/)[1];
function simulate(detail, label, query = 'Artist Song', expected, heading = 'Song', media) {
  let clicks = 0;
  const visible = {getClientRects: () => [1]};
  const input = {...visible, value: query};
  const button = {...visible, click: () => clicks++,
    getAttribute: name => name === 'aria-label' ? label : null};
  const card = {...visible, innerText: heading + '\n' + detail,
    querySelector: () => ({innerText: heading}),
    querySelectorAll: selector => selector.includes('"Play"') && label !== 'Play' ? [] : [button]};
  const state = vm.runInNewContext(ui, {
    EXPECTED_JSON: expected || {artist: 'Artist', title: 'Song', query: 'Artist Song'},
    MODE_JSON: 'play', navigator: {mediaSession:{metadata:media}}, location: {origin:'https://www.deezer.com'},
    getComputedStyle: () => ({}), document: {
      querySelectorAll: s => s.includes('search_field') ? [input] :
        s.includes('top_result') ? [card] : []
    }
  });
  return media ? state.correctTrack : clicks;
}
test('exact localized track cards play once', () => {
  assert.equal(simulate('Track • Artist', 'Play'), 1);
  assert.equal(simulate('Track•Artist', 'Play'), 1);
  assert.equal(simulate('Трек · Artist', 'Слушать'), 1);
});
test('reject unrelated cards, controls and stale queries', () => {
  assert.equal(simulate('Album • Artist', 'Play'), 0);
  assert.equal(simulate('Track • Artist II', 'Play'), 0);
  assert.equal(simulate('Track • Artist', 'Pause'), 0);
  assert.equal(simulate('Track • Artist', 'Play', 'Other'), 0);
});

for (const [code, artist, title] of [
  ['eyJhcnRpc3QiOiJWQUxPUkFOVCIsInRpdGxlIjoiU1VQRVJQT1dFUiJ9','VALORANT Music, KISS OF LIFE & Mark Tuan','SUPERPOWER'],
  ['eyJhcnRpc3QiOiJBdXJlbGlvIFZvbHRhaXJlIiwidGl0bGUiOiJCcmFpbnMhIn0','Aurelio Voltaire',"BRAINS! (from the Cartoon Network's GRIM and EVIL)"]
]) {
  test('marked search link and credit variations: ' + title, () => {
    const click = runClick('https://www.deezer.com/track/0?utm_source=chatgpt.com#deezer-chat-play=' + code);
    assert.equal(click.launched, 'deezer-chat-play://play/' + code);
    const e = JSON.parse(Buffer.from(code, 'base64url'));
    e.query = e.artist + ' ' + e.title;
    const args = ['Track • ' + artist, 'Play', e.query, e, title];
    assert.equal(simulate(...args), 1);
    assert.equal(simulate(...args, {artist,title}), true);
    assert.equal(simulate(...args, {artist,title:title+' (Remix)'}), false);
    assert.equal(simulate(...args, {artist:'Other',title}), false);
  });
}

test('SUPERPOWER: skip album and play only a unique matching track row', () => {
  const e = {title:'SUPERPOWER', artist:'VALORANT', query:'VALORANT SUPERPOWER'};
  const visible = {getClientRects: () => [1]};
  const clicked = [];
  const play = id => ({...visible, getAttribute:k => k==='aria-label'?'Play':null, click:()=>clicked.push(id)});
  const album = {...visible, innerText:'SUPERPOWER\n\nAlbum • VALORANT, KISS OF LIFE, Mark Tuan',
    querySelector:()=>({innerText:e.title}), contains:()=>false, querySelectorAll:()=>[play('album')]};
  function track(artist) {
    const row = {contains:()=>false, querySelectorAll:s => s.includes('/track/') ? [] : s.includes('artist') ?
      [{...visible, innerText:artist}] : [play(artist)]};
    return {...visible, innerText:e.title, closest:()=>row};
  }
  const run = (...items) => vm.runInNewContext(ui, {
    EXPECTED_JSON:e, MODE_JSON:'play', navigator:{}, location:{origin:'https://www.deezer.com'},
    getComputedStyle:()=>({}), document:{querySelectorAll:s =>
      s.includes('search_field') ? [{...visible,value:e.query}] :
      s.includes('top_result') ? [album] : s.includes('/track/') ? items : []}
  });
  run();
  run(track('Other'));
  run(track(e.artist),track(e.artist));
  assert.deepEqual(clicked, []);
  run(track('Other'),track(e.artist));
  assert.deepEqual(clicked, ['VALORANT']);
});

test('DADDY: match Korean PSY credit in search and media session', () => {
  const e = {artist:'PSY',title:'DADDY',query:'PSY DADDY'};
  const args = ['Track • 싸이 (PSY), CL','Play',e.query,e,e.title];
  assert.equal(simulate(...args),1);
  assert.equal(simulate(...args,{title:e.title,artist:'싸이 (PSY)'}),true);
  assert.equal(simulate('Track • Other (PSY)','Play',e.query,e,e.title),0);
});
test('SUPERPOWER: open album heading, then find track after search field clears', () => {
  const e = {artist:'VALORANT',title:'SUPERPOWER',query:'VALORANT SUPERPOWER'};
  const clicks = [];
  const node = innerText => ({innerText,getClientRects:()=>[1],closest:()=>null});
  const heading = {...node(e.title),click:()=>clicks.push('heading')};
  const album = {...node('SUPERPOWER\n\nAlbum • VALORANT, KISS OF LIFE, Mark Tuan'),querySelector:()=>heading};
  const play = {...node(''),getAttribute:k=>k==='aria-label'?'Play':null,click:()=>clicks.push('track')};
  const row = {...node('1 SUPERPOWER VALORANT 2:30'),querySelectorAll:s =>
    s.startsWith('span') ? [node('SUPERPOWER'),node('VALORANT')] : [play]};
  const run = (mode,browse) => vm.runInNewContext(ui,{
    MODE_JSON:mode, EXPECTED_JSON:{...e,browse}, navigator:{},getComputedStyle:()=>({}),
    location:{origin:'https://www.deezer.com',pathname:browse?'/us/album/123':'/us/'},
    document:{querySelectorAll:s=>s.includes('search_field')?[{...node(''),value:browse?'':e.query}]:
      !browse && s.includes('top_result')?[album]:browse && s.startsWith('.datagrid-row')?[row]:[]}
  });
  run('browse',false);
  run('play',true);
  assert.deepEqual(clicks,['heading','track']);
});

test('Desktop /us/ catalog after album click: find an unmarked row by duration', () => {
  const clicks = [];
  const node = innerText => ({innerText,getClientRects:()=>[1],closest:()=>null});
  const title = node('SUPERPOWER');
  const artist = node('VALORANT');
  const play = {...node(''),getAttribute:k=>k==='aria-label'?'Play':null,click:()=>clicks.push('track')};
  const row = {...node('1 SUPERPOWER VALORANT 2:30'),querySelector:s=>s.includes('.masthead')?null:play,
    querySelectorAll:s=>s.startsWith('span')?[title,artist]:[play]};
  title.parentElement = row;
  const catalog = {querySelector:()=>null,querySelectorAll:s=>s.startsWith('p,')?[title]:[]};
  const heading = {...node('SUPERPOWER'),closest:()=>catalog};
  const run = () => vm.runInNewContext(ui,{
    MODE_JSON:'play', EXPECTED_JSON:{title:'SUPERPOWER',artist:'VALORANT',query:'VALORANT SUPERPOWER',browse:true},
    navigator:{},getComputedStyle:()=>({}), location:{origin:'https://www.deezer.com',pathname:'/us/'},
    document:{querySelectorAll:s=>s.startsWith('.catalog-content')?[heading]:[]}
  });
  run();
  assert.deepEqual(clicks,['track']);
  artist.innerText = 'Other';
  run();
  assert.deepEqual(clicks,['track']);
});
test('In-Grid: preserve Radio Edit across punctuation variants and reject other versions', () => {
  const e = {artist:'In-Grid',title:'Tu Es Foutu (Radio Edit)',query:'In-Grid Tu Es Foutu Radio Edit'};
  const run = title => simulate('Track • In Grid','Play',e.query,e,title);
  assert.equal(run('Tu es foutu - Radio Edit'),1);
  assert.equal(run('Tu es foutu [Radio Edit]'),1);
  assert.equal(run('Tu es foutu'),0);
  assert.equal(run('Tu es foutu (Club Mix)'),0);
});

test('In-Grid: duplicate Desktop search rows on /us/ use the first matching credit only', () => {
  const clicks = [];
  const node = innerText => ({innerText,getClientRects:()=>[1],closest:()=>null});
  const e = {artist:'In-Grid',title:'Tu Es Foutu (Radio Edit)',query:'In-Grid Tu Es Foutu Radio Edit'};
  const title = {...node(e.title),tagName:'H2'};
  const row = i => ({...node(e.title),querySelectorAll:s => s.startsWith('h2')?[title]:
    s.startsWith('span')?[title,node('In-Grid')]:[{...node(''),getAttribute:k=>k==='aria-label'?'Play':null,click:()=>clicks.push(i)}]});
  vm.runInNewContext(ui,{MODE_JSON:'play',EXPECTED_JSON:e,navigator:{},getComputedStyle:()=>({}),
    location:{origin:'https://www.deezer.com',pathname:'/us/'},
    document:{querySelectorAll:s=>s.includes('search_field')?[{...node(''),value:e.query}]:
      s.includes('[data-testid="row"]')?[row(1),row(2)]:[]}});
  assert.deepEqual(clicks,[1]);
});
test('SUPERPOWER: data-testid masthead only plays a verified single-track release', () => {
  const clicks = [];
  const node = innerText => ({innerText,getClientRects:()=>[1]});
  const catalog = {querySelectorAll:()=>[]};
  const mast = {...node('SUPERPOWER 11 tracks'),querySelectorAll:s=>s.startsWith('a,')?[node('VALORANT')]:
    [{...node(''),getAttribute:k=>k==='aria-label'?'Play':null,click:()=>clicks.push('play')}]};
  const heading = {...node('SUPERPOWER'),closest:s=>s.includes('[data-testid="masthead"]')?mast:catalog};
  const run = () => vm.runInNewContext(ui,{MODE_JSON:'play',
    EXPECTED_JSON:{artist:'VALORANT',title:'SUPERPOWER',query:'VALORANT SUPERPOWER',browse:true},
    navigator:{},getComputedStyle:()=>({}),location:{origin:'https://www.deezer.com',pathname:'/us/'},
    document:{querySelectorAll:s=>s.includes(',h1,h2,')?[heading]:[]}});
  run();
  assert.deepEqual(clicks,[]);
  mast.innerText='SUPERPOWER 1 track';
  run();
  assert.deepEqual(clicks,['play']);
});

function playRows(artist,title,credits,album=false) {
  const clicks = [];
  const node = innerText => ({innerText,getClientRects:()=>[1],closest:()=>null});
  const rows = credits.map((credit,index) => {
    const controls = ['Play with lyrics',credit,'Add to Favorite tracks','View menu'].map(label =>
      ({...node(''),getAttribute:k=>k==='aria-label'?label:null,click:()=>clicks.push([index,label])}));
    const heading = {...node(title),tagName:'H2'};
    return {...node(title),querySelectorAll:s=>s.startsWith('button')?controls:album?[]:
      s.startsWith('h2')?[heading]:[heading,node(artist)]};
  });
  const catalog = {querySelectorAll:s=>s.includes('[role="row"]')?rows:[]};
  const mast = {...node('1 track'),querySelectorAll:()=>[node(artist)]};
  const heading = {...node(title),closest:s=>s.includes('masthead')?mast:catalog};
  const query = artist+' '+title;
  vm.runInNewContext(ui,{MODE_JSON:'play',EXPECTED_JSON:{artist,title,query,browse:album},
    navigator:{},getComputedStyle:()=>({}),location:{origin:'https://www.deezer.com',pathname:'/us/'},
    document:{querySelectorAll:s=>s.includes('search_field')?[{...node(''),value:album?'':query}]:
      album && s.includes(',h1,h2,')?[heading]:catalog.querySelectorAll(s)}});
  return clicks;
}
test('SUPERPOWER: play named row on album without a title cell',()=>{
  const label = 'Play SUPERPOWER by VALORANT';
  assert.deepEqual(playRows('VALORANT','SUPERPOWER',[label],true),[[0,label]]);
});
test('In-Grid: choose first exact named control; skip lyrics, short edit and remix',()=>{
  const label = 'Play Tu Es Foutu (Radio Edit) by In-Grid';
  const other = ['Play Tu Es Foutu (Short Radio Edit) by In-Grid',
    'Play Tu Es Foutu 2012 (Stefy De Cicco Remix Radio Edit) by In-Grid',
    'Play Tu Es Foutu (Radio Edit) by Other'];
  const run = credits=>playRows('In-Grid','Tu Es Foutu (Radio Edit)',credits);
  assert.deepEqual(run(other),[]);
  assert.deepEqual(run([...other,label,label]),[[3,label]]);
});
test('Named play control accepts by within the title',()=>{
  const label = 'Play Stand by Me by Artist';
  assert.deepEqual(playRows('Artist','Stand by Me',[label]),[[0,label]]);
});

for (const [payload,canonical] of [
  ['eyJhcnRpc3QiOiJHaXBzeSBLaW5ncyIsInRpdGxlIjoiQmFtYm9sZW8ifQ','Bamboléo'],
  ['eyJhcnRpc3QiOiJSaWNjaGkgZSBQb3ZlcmkiLCJ0aXRsZSI6IlNhcmHigJkgUGVyY2hlIFRpIEFtbyJ9','Sarà perché ti amo']
]) {
  test('original link, card, named button and media: '+canonical,()=>{
    const click=runClick('https://www.deezer.com/track/0?utm_source=chatgpt.com#deezer-chat-play='+payload);
    assert.equal(click.launched,'deezer-chat-play://play/'+payload);
    const e=JSON.parse(Buffer.from(payload,'base64url'));
    e.query=e.artist+' '+e.title;
    const args=['Track • '+e.artist,'Play',e.query,e,canonical];
    assert.equal(simulate(...args),1);
    assert.equal(simulate(...args,{artist:e.artist,title:canonical.normalize('NFD')}),true);
    const label='Play '+canonical+' by '+e.artist;
    assert.deepEqual(playRows(e.artist,e.title,[label]),[[0,label]]);
    assert.deepEqual(playRows(e.artist,e.title,['Play '+canonical+' (Remix) by '+e.artist]),[]);
  });
}
test('Latin accents and apostrophe variants work in either direction',()=>{
  for (const [artist,title,label] of [
    ['Müller','Bamboléo','Play Bamboleo by Muller'],
    ['Muller',"Sara' Perche Ti Amo",'Play Sarà perché ti amo by Müller'],
    ['Artist',"Don't",'Play Don’t by Artist']
  ]) assert.deepEqual(playRows(artist,title,[label]),[[0,label]]);
});
test('preserve internal punctuation, non-Latin marks and the actual search query',()=>{
  assert.deepEqual(playRows('Artist',"Don't",['Play Dont by Artist']),[]);
  assert.deepEqual(playRows('Artist','все',['Play всё by Artist']),[]);
  assert.deepEqual(playRows('Artist','か',['Play が by Artist']),[]);
  const e={artist:'Artist',title:'Été',query:'Artist Été'};
  assert.equal(simulate('Track • Artist','Play','Artist Ete',e,'Été'),0);
});

test('fallback query removes trailing vowel apostrophe and retains internal apostrophes',()=>{
  const state=vm.runInNewContext(ui,{MODE_JSON:'inspect',
    EXPECTED_JSON:{artist:'Müller',title:'Sara’',query:'Müller Sara’ Don’t'},
    navigator:{},location:{origin:'https://www.deezer.com'},document:{querySelectorAll:()=>[]}});
  assert.equal(state.retryQuery,"Muller Sara Don't");
});
