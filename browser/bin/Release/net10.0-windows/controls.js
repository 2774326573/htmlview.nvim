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
  const parentOf = el => el && (el.parentElement || (el.getRootNode && el.getRootNode().host) || null);
  const trackerKey = Symbol.for('htmlview.nvim.pointer');
  if (!window[trackerKey]) {
    const state = { x: null, y: null, target: null };
    const record = e => {
      state.x = e.clientX;
      state.y = e.clientY;
      state.target = e.target;
    };
    window.addEventListener('pointermove', record, { passive: true, capture: true });
    window.addEventListener('pointerdown', record, { passive: true, capture: true });
    window.addEventListener('wheel', record, { passive: true, capture: true });
    window[trackerKey] = state;
  }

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
  const scrollTargetKey = Symbol.for('htmlview.nvim.scrollTarget');
  const rootScroller = document.scrollingElement || document.documentElement;
  const canScroll = (el, isHoriz) => {
    if (!el || el.nodeType !== 1) return false;
    const cs = getComputedStyle(el);
    if (isHoriz) return el.scrollWidth > el.clientWidth + 1 && /(auto|scroll|overlay)/.test(cs.overflowX);
    return el.scrollHeight > el.clientHeight + 1 && /(auto|scroll|overlay)/.test(cs.overflowY);
  };
  const flashScrollTarget = el => {
    if (!el || el === rootScroller || el === document.body || el === document.documentElement) return;
    const prev = el.style.outline;
    el.style.outline = '2px solid #58c4ff';
    setTimeout(() => { if (el.isConnected) el.style.outline = prev; }, 450);
  };

  if (action === 'resetScroll') {
    clear();
    delete window[scrollTargetKey];
    return { hints: 0 };
  }
  if (action === 'scrollTargets') {
    clear();
    const list = [];
    const seen = new Set();
    const addTarget = (el, isGlobal) => {
      if (!el || seen.has(el)) return;
      seen.add(el);
      list.push({ el, isGlobal });
    };
    if (rootScroller) addTarget(rootScroller, true);
    for (const el of queryAllDeep('*')) {
      if (el === document.body || el === document.documentElement || el === rootScroller) continue;
      if (!canScroll(el, false) && !canScroll(el, true)) continue;
      const r = el.getBoundingClientRect();
      if (r.width < 60 || r.height < 60 || r.bottom <= 0 || r.top >= innerHeight || r.left >= innerWidth || r.right <= 0) continue;
      addTarget(el, false);
    }
    const targets = list.slice(0, value.length ** 2);
    const layer = document.createElement('div');
    layer.style.cssText = 'all:initial!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
    const shadow = layer.attachShadow({ mode: 'closed' });
    const items = new Map();
    targets.forEach(({ el, isGlobal }, i) => {
      const label = targets.length <= value.length ? value[i] : value[Math.floor(i / value.length)] + value[i % value.length];
      const r = isGlobal ? { left: 10, top: 10 } : el.getBoundingClientRect();
      const active = isGlobal ? !window[scrollTargetKey] : window[scrollTargetKey] === el;
      const badge = document.createElement('span');
      const dir = (canScroll(el, false) ? '↕' : '') + (canScroll(el, true) ? '↔' : '');
      const tag = isGlobal ? '全局' : '局部';
      badge.textContent = `${label.toUpperCase()} ${tag}${dir}${active ? ' ✓' : ''}`;
      badge.style.cssText = 'position:absolute;background:#58c4ff;color:#0d1a26;border:1px solid #164e70;border-radius:4px;padding:1px 6px;font: bold 14px/19px monospace;box-shadow:0 1px 4px #0007';
      badge.style.left = Math.min(innerWidth - 96, Math.max(0, r.left + 4)) + 'px';
      badge.style.top = Math.min(innerHeight - 26, Math.max(0, r.top + 4)) + 'px';
      shadow.append(badge);
      items.set(label, { el, badge, isGlobal });
    });
    if (items.size) {
      document.documentElement.append(layer);
      window[key] = { layer, items };
    }
    return { hints: items.size };
  }
  if (action === 'pickScroll') {
    const entry = clear()?.items.get(value);
    if (!entry) return { hints: 0, missing: true };
    if (entry.isGlobal) {
      delete window[scrollTargetKey];
    } else {
      window[scrollTargetKey] = entry.el;
      flashScrollTarget(entry.el);
    }
    return { hints: 0 };
  }
  if (action === 'scroll') {
    const { x, y, pages, edge } = value;
    const locked = window[scrollTargetKey];
    const target = (locked && locked.isConnected) ? locked : rootScroller;
    if (!target) return {};
    const top = edge === 'top' ? 0 : edge === 'bottom' ? target.scrollHeight
      : target.scrollTop + y + pages * target.clientHeight;
    const left = target.scrollLeft + x;
    target.scrollTo({ top, left, behavior: 'instant' });
    return { scrollY: target.scrollTop, scrollX: target.scrollLeft };
  }

  if (action === 'hints') {
    clear();
    const interactiveSel = [
      'a[href]', 'button', 'input', 'textarea', 'select', 'summary',
      '[role=button]', '[role=link]', '[role=tab]', '[role=menuitem]',
      '[role=slider]', '[role=switch]', '[role=checkbox]', '[role=option]',
      '[contenteditable=true]', '[onclick]', '[tabindex]:not([tabindex="-1"])',
      // Common video player controls (Bilibili, YouTube, generic HTML5 players).
      '.bpx-player-ctrl-btn', '.bpx-player-ctrl-item', '.bpx-player-ctrl-setting-menu-item',
      '.ytp-button', '.ytp-menuitem', '[class*="ctrl-btn"]', '[class*="control-btn"]',
    ].join(',');
    const picked = new Set();
    const candidates = [];
    const addCandidate = el => {
      if (picked.has(el) || el.matches(':disabled,[aria-disabled=true]') || !visible(el)) return;
      picked.add(el);
      candidates.push(el);
    };
    for (const el of queryAllDeep(interactiveSel)) addCandidate(el);
    // Support SPA clickable cards/items (Vue/React @click/onClick with cursor: pointer).
    const scanPointer = (root = document) => {
      for (const el of root.querySelectorAll('*')) {
        if (el.shadowRoot) scanPointer(el.shadowRoot);
        if (picked.has(el) || el.matches('html,body,script,style,noscript,template,svg,path')) continue;
        const r = el.getBoundingClientRect();
        if (r.width < 12 || r.height < 12 || r.bottom <= 0 || r.top >= innerHeight || r.left >= innerWidth || r.right <= 0) continue;
        if (r.width > innerWidth * 0.9 && r.height > innerHeight * 0.9) continue;
        if (getComputedStyle(el).cursor !== 'pointer') continue;
        const parent = el.parentElement;
        if (parent && getComputedStyle(parent).cursor === 'pointer') continue;
        if (el.querySelector(interactiveSel)) continue;
        addCandidate(el);
      }
    };
    scanPointer(document);
    const elements = candidates.slice(0, value.length ** 2);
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
  if (action === 'cursor') {
    const ckey = Symbol.for('htmlview.nvim.cursor');
    const op = value && value.op;
    if (op === 'hide') {
      const old = window[ckey];
      if (old) {
        old.layer.remove();
        delete window[ckey];
      }
      window.getSelection()?.removeAllRanges();
      return {};
    }
    const ensureCursor = () => {
      let st = window[ckey];
      if (st && st.layer.isConnected) return st;
      const layer = document.createElement('div');
      layer.style.cssText = 'all:initial!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
      const shadow = layer.attachShadow({ mode: 'closed' });
      const box = document.createElement('div');
      box.style.cssText = 'position:fixed;display:none;pointer-events:none;border:2px solid #ff9e2c;background:rgba(255,158,44,0.12);border-radius:4px;box-sizing:border-box';
      const dot = document.createElement('div');
      dot.style.cssText = 'position:fixed;width:16px;height:16px;margin:-8px 0 0 -8px;border-radius:50%;background:rgba(255,158,44,0.85);border:2px solid #17202d;box-shadow:0 0 0 2px rgba(255,255,255,0.85),0 2px 6px rgba(0,0,0,0.45);box-sizing:border-box';
      const pin = document.createElement('div');
      pin.style.cssText = 'position:absolute;left:50%;top:50%;width:4px;height:4px;margin:-2px 0 0 -2px;border-radius:50%;background:#17202d';
      dot.append(pin);
      shadow.append(box, dot);
      document.documentElement.append(layer);
      st = { x: Math.round(innerWidth / 2), y: Math.round(innerHeight / 2), layer, dot, box, anchor: null };
      dot.style.left = st.x + 'px';
      dot.style.top = st.y + 'px';
      window[ckey] = st;
      return st;
    };
    const caretAt = (x, y) => {
      if (document.caretRangeFromPoint) {
        const r = document.caretRangeFromPoint(x, y);
        if (r && r.startContainer) return { node: r.startContainer, offset: r.startOffset };
      }
      if (document.caretPositionFromPoint) {
        const p = document.caretPositionFromPoint(x, y);
        if (p && p.offsetNode) return { node: p.offsetNode, offset: p.offset };
      }
      return null;
    };
    const setCursorVisual = (st, visual) => {
      st.dot.style.background = visual ? 'rgba(97,175,239,0.9)' : 'rgba(255,158,44,0.85)';
      if (visual) st.box.style.display = 'none';
    };
    const findClickable = el => {
      if (!el || el === document.body || el === document.documentElement) return null;
      return el.closest('a[href],button,input,textarea,select,summary,[role=button],[role=link],[contenteditable=true],[onclick]') || el;
    };
    if (op === 'show') {
      const st = ensureCursor();
      setCursorVisual(st, false);
      return { cursorX: st.x, cursorY: st.y };
    }
    if (op === 'select_start') {
      const st = ensureCursor();
      st.anchor = caretAt(st.x, st.y);
      setCursorVisual(st, true);
      window.getSelection()?.removeAllRanges();
      return { cursorX: st.x, cursorY: st.y };
    }
    if (op === 'select_clear') {
      const st = window[ckey];
      if (st) {
        st.anchor = null;
        setCursorVisual(st, false);
      }
      window.getSelection()?.removeAllRanges();
      return {};
    }
    if (op === 'yank') {
      const sel = window.getSelection();
      const text = sel ? sel.toString() : '';
      const st = window[ckey];
      if (st) {
        st.anchor = null;
        setCursorVisual(st, false);
      }
      if (!text) return { copied: 0, missing: true };
      return (async () => {
        let ok = false;
        try { ok = document.execCommand('copy'); } catch {}
        if (!ok && navigator.clipboard?.writeText) {
          try { await navigator.clipboard.writeText(text); ok = true; } catch {}
        }
        sel?.removeAllRanges();
        return { copied: ok ? text.length : 0 };
      })();
    }
    if (op === 'move') {
      const st = ensureCursor();
      let nx = st.x + (Number(value.dx) || 0);
      let ny = st.y + (Number(value.dy) || 0);
      const pad = 28;
      let sx = 0, sy = 0;
      if (ny > innerHeight - pad) { sy = ny - (innerHeight - pad); ny = innerHeight - pad; }
      else if (ny < pad) { sy = ny - pad; ny = pad; }
      if (nx > innerWidth - pad) { sx = nx - (innerWidth - pad); nx = innerWidth - pad; }
      else if (nx < pad) { sx = nx - pad; nx = pad; }
      if (sx || sy) window.scrollBy({ left: sx, top: sy, behavior: 'instant' });
      st.x = Math.min(Math.max(nx, 8), Math.max(8, innerWidth - 8));
      st.y = Math.min(Math.max(ny, 8), Math.max(8, innerHeight - 8));
      st.dot.style.left = st.x + 'px';
      st.dot.style.top = st.y + 'px';
      if (value.select && st.anchor) {
        setCursorVisual(st, true);
        const end = caretAt(st.x, st.y);
        const sel = window.getSelection();
        if (end && sel) {
          try { sel.setBaseAndExtent(st.anchor.node, st.anchor.offset, end.node, end.offset); } catch {}
        }
      } else {
        setCursorVisual(st, false);
        const hit = findClickable(deepElementFromPoint(st.x, st.y));
        if (hit && hit.matches && hit.matches('a[href],button,input,textarea,select,summary,[role=button],[role=link],[contenteditable=true],[onclick]')) {
          const r = hit.getBoundingClientRect();
          st.box.style.display = 'block';
          st.box.style.left = r.left + 'px';
          st.box.style.top = r.top + 'px';
          st.box.style.width = r.width + 'px';
          st.box.style.height = r.height + 'px';
        } else {
          st.box.style.display = 'none';
        }
      }
      return { cursorX: st.x, cursorY: st.y };
    }
    if (op === 'click') {
      const st = window[ckey];
      if (!st || !st.layer.isConnected) return { missing: true };
      const raw = deepElementFromPoint(st.x, st.y);
      const el = findClickable(raw);
      if (!el) return { missing: true };
      const editing = el.matches ? el.matches(editor) : false;
      if (editing) el.focus();
      else el.click();
      return { editing, title: document.title };
    }
    return {};
  }
  return {};
}
