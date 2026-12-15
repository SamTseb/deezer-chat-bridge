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
