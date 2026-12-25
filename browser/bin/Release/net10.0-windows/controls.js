// Executed in the top-level document. Only structured values cross from the editor.
function htmlviewControl({ action, value }) {
  // Hint clicks can create history entries that the browser toolbar skips.
  if (action === 'back' || action === 'forward') {
    history.go(action === 'back' ? -1 : 1);
    return {};
  }
  if (['find', 'next', 'previous', 'clear'].includes(action)) {
    const key = Symbol.for('htmlview.nvim.find');
    const reset = () => {
      CSS.highlights.delete('htmlview-match');
      CSS.highlights.delete('htmlview-selected');
      window[key]?.style.remove();
      delete window[key];
    };
    if (action === 'clear' || action === 'find') reset();
    if (action === 'find' && value && document.body) {
      const style = document.createElement('style');
      style.textContent = '::highlight(htmlview-match){background:#ffe577;color:#28220a}' +
        '::highlight(htmlview-selected){background:#fd873d;color:#141515}';
      document.documentElement.append(style);
      const matches = [];
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      const text = value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const re = new RegExp(text, 'giu');
      while (matches.length < 2000 && walker.nextNode()) {
        const node = walker.currentNode;
        if (!node.parentElement || node.parentElement.closest('script,style,template,noscript,[hidden]')) continue;
        for (const hit of node.data.matchAll(re)) {
          const range = new Range();
          range.setStart(node, hit.index);
          range.setEnd(node, hit.index + hit[0].length);
          if (range.getClientRects().length && getComputedStyle(node.parentElement).visibility === 'visible') matches.push(range);
          if (matches.length >= 2000) break;
        }
      }
      window[key] = { style, matches, index: 0 };
      CSS.highlights.set('htmlview-match', new Highlight(...matches));
    }
    const state = window[key];
    if (!state?.matches.length) return { match: 0, matches: 0 };
    const n = state.matches.length;
    state.index = (state.index + n + (action === 'next' ? 1 : action === 'previous' ? -1 : 0)) % n;
    const selected = state.matches[state.index];
    CSS.highlights.set('htmlview-selected', new Highlight(selected));
    selected.startContainer.parentElement?.scrollIntoView({ block: 'nearest', behavior: 'instant' });
    const box = selected.getBoundingClientRect();
    if (box.top < 0 || box.bottom > innerHeight) window.scrollBy(0, box.top - innerHeight / 2);
    return { match: state.index + 1, matches: n };
  }
  const key = Symbol.for('htmlview.nvim.hints');
  const clear = () => {
    const old = window[key];
    if (old) {
      old.layer.remove();
      delete window[key];
    }
    return old;
  };
  const editor = 'input:not([type=hidden]):not([type=button]):not([type=checkbox]):not([type=radio]):not([type=submit]):not([type=reset]):not([type=file]),textarea,select,[contenteditable=true]';
  const deepElementFromPoint = (x, y) => {
    let el = document.elementFromPoint(x, y);
    while (el?.shadowRoot) {
      const inner = el.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === el) break;
      el = inner;
    }
    return el;
  };
  const queryAllDeep = (selector, root = document, out = []) => {
    out.push(...root.querySelectorAll(selector));
    for (const node of root.querySelectorAll('*')) {
      if (node.shadowRoot) queryAllDeep(selector, node.shadowRoot, out);
    }
    return out;
  };
  const visible = el => {
    const r = el.getBoundingClientRect();
    if (!r.width || !r.height || r.bottom <= 0 || r.top >= innerHeight || r.left >= innerWidth || r.right <= 0) return false;
    const x = (Math.max(r.left, 0) + Math.min(r.right, innerWidth)) / 2;
    const y = (Math.max(r.top, 0) + Math.min(r.bottom, innerHeight)) / 2;
    const hit = deepElementFromPoint(x, y);
    return hit === el || el.contains(hit);
  };

  if (action === 'media') {
    const elements = [...document.querySelectorAll('video,audio')];
    const media = elements.find(m => !m.paused && visible(m)) || elements.find(visible)
      || elements.find(m => !m.paused) || elements[0];
    if (!media) return { missing: true };
    return (async () => {
      if (value === 'toggle') {
        if (media.paused) await media.play();
        else media.pause();
      } else if (value === 'mute') media.muted = !media.muted;
      else if (Number.isFinite(value) && Number.isFinite(media.duration))
        media.currentTime = Math.min(media.duration, Math.max(0, media.currentTime + value));
      return { mediaTime: media.currentTime, paused: media.paused, muted: media.muted };
    })();
  }
  if (action === 'scroll') {
    // Prefer the main document, then a scrolling panel on app-style pages.
    let target = document.scrollingElement;
    if (!target) return {};
    if (target.scrollHeight <= target.clientHeight + 1) {
      for (let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2); el; el = el.parentElement) {
        if (el.scrollHeight > el.clientHeight && /auto|scroll/.test(getComputedStyle(el).overflowY)) {
          target = el;
          break;
        }
      }
    }
    const { x, y, pages, edge } = value;
    const top = edge === 'top' ? 0 : edge === 'bottom' ? target.scrollHeight
      : target.scrollTop + y + pages * target.clientHeight;
    target.scrollTo({ top, left: target.scrollLeft + x, behavior: 'instant' });
    return { scrollY: target.scrollTop, scrollX: target.scrollLeft };
  }

  if (action === 'hints') {
    clear();
    const elements = queryAllDeep('a[href],button,input,textarea,select,summary,[role=button],[role=link],[contenteditable=true],[onclick]')
      .filter(el => !el.matches(':disabled,[aria-disabled=true]') && visible(el))
      .slice(0, value.length ** 2);
    const layer = document.createElement('div');
    layer.style.cssText = 'all:initial!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
    const shadow = layer.attachShadow({mode:'closed'});
    const items = new Map();
    elements.forEach((el, i) => {
      const label = elements.length <= value.length ? value[i] : value[Math.floor(i/value.length)] + value[i%value.length];
      const r = el.getBoundingClientRect();
      const badge = document.createElement('span');
      badge.textContent = label.toUpperCase();
      badge.style.cssText = 'position:absolute;background:#ffde70;color:#17202d;border:1px solid #614813;border-radius:4px;padding:1px 5px;font: bold 15px/19px monospace;box-shadow:0 1px 4px #0007';
      badge.style.left = Math.min(innerWidth - 33, Math.max(0, r.left)) + 'px';
      badge.style.top = Math.min(innerHeight - 24, Math.max(0, r.top)) + 'px';
      shadow.append(badge);
      items.set(label, {el, badge});
    });
    if (items.size) {
      document.documentElement.append(layer);
      window[key] = {layer, items};
    }
    return { hints: items.size };
  }
  if (action === 'prefix') {
    window[key]?.items.forEach(({badge}, label) => badge.hidden = !label.startsWith(value));
    return {};
  }
  if (action === 'cancel') { clear(); return { hints: 0 }; }
  if (action === 'pick' || action === 'input') {
    const el = action === 'input' ? queryAllDeep(editor).find(e => !e.disabled && visible(e))
      : clear()?.items.get(value)?.el;
    if (!el || !el.isConnected || !visible(el)) return { hints: 0, missing: true };
    const editing = el.matches(editor);
    if (editing) el.focus();
    else el.click();
    return { hints: 0, editing, title: document.title };
  }
  return {};
}
