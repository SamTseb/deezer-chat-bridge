(() => {
  'use strict';
  const deezerHosts = new Set(['www.deezer.com', 'deezer.com']);
  const chatHosts = new Set(['chatgpt.com', 'chat.openai.com']);
  const marker = /^#deezer-chat-play=([A-Za-z0-9_-]{1,2048})$/;

  function parseLink(raw) {
    try {
      const url = new URL(raw);
      if (url.protocol !== 'https:' || !deezerHosts.has(url.hostname) ||
          url.port || url.username || url.password ||
          !/^\/(?:[a-z]{2}(?:-[a-z]{2})?\/)?track\/[0-9]+\/?$/i.test(url.pathname)) return null;
      const match = marker.exec(url.hash);
      if (!match) return null;
      const encoded = match[1];
      if (encoded.length % 4 === 1) return null;
      const base64 = encoded.replace(/-/g, '+').replace(/_/g, '/');
      const bytes = Uint8Array.from(atob(base64), c => c.charCodeAt(0));
      const data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
      if (!data || typeof data !== 'object' || Array.isArray(data) ||
          Object.keys(data).length !== 2 || !Object.hasOwn(data, 'artist') || !Object.hasOwn(data, 'title')) return null;
      for (const value of [data.artist, data.title]) {
        if (typeof value !== 'string' || !value.trim() || value.length > 300 || /[\x00-\x1f\x7f]/.test(value)) return null;
      }
      return { protocol: 'deezer-chat-play://play/' + encoded, artist: data.artist, title: data.title };
    } catch { return null; }
  }

  function launch(request) {
    // Keep the browser's normal external protocol confirmation intact.
    window.location.assign(request.protocol);
  }

  if (chatHosts.has(location.hostname)) {
    window.addEventListener('click', event => {
      if (!event.isTrusted || event.button !== 0 || event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return;
      const anchor = event.composedPath().find(node => node && node.tagName === 'A' && typeof node.href === 'string');
      if (!anchor) return;
      const request = parseLink(anchor.href);
      if (!request) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      launch(request);
    }, { capture: true });
  } else if (deezerHosts.has(location.hostname)) {
    // Fallback when ChatGPT opens a new tab instead of exposing an actual anchor.
    // Never launch automatically on page load; require an explicit click.
    const request = parseLink(location.href);
    if (!request || !document.body) return;
    const host = document.createElement('div');
    host.style.cssText = 'position:fixed;top:16px;right:16px;z-index:2147483647;';
    const shadow = host.attachShadow({mode:'closed'});
    const panel = document.createElement('div');
    panel.style.cssText = 'background:#202124;color:white;border:1px solid #777;border-radius:12px;padding:14px;max-width:320px;font:14px system-ui;box-shadow:0 4px 18px #0005;';
    const title = document.createElement('div');
    title.textContent = request.artist + ' — ' + request.title;
    title.style.cssText = 'margin-bottom:10px;overflow-wrap:anywhere;';
    const play = document.createElement('button');
    play.textContent = 'Play in Deezer Desktop';
    play.style.cssText = 'padding:8px 12px;cursor:pointer;border:0;border-radius:6px;';
    play.addEventListener('click', event => { if (event.isTrusted) launch(request); });
    const close = document.createElement('button');
    close.textContent = '×';
    close.setAttribute('aria-label','Close');
    close.style.cssText = 'margin-left:8px;padding:8px;cursor:pointer;';
    close.addEventListener('click', () => host.remove());
    panel.append(title, play, close);
    shadow.append(panel);
    document.body.append(host);
  }
})();
