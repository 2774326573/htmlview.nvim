(op, data) => {
  const key = '__htmlviewBilingual';
  if (op === 'reset' || op === 'start') {
    window[key]?.clear();
    delete window[key];
    if (op === 'reset') return;
    const outputs = new Map();
    const blocks = 'h1,h2,h3,h4,h5,h6,p,li,blockquote,figcaption,td,th,summary,dt,dd,div,article,section,span,a';
    const skip = 'script,style,code,pre,textarea,form,input,button,select,svg,math,[contenteditable],[hidden],[aria-hidden=true],[data-hv-translation]';
    let pending, count = 0;
    const read = el => el.innerText.trim().replace(/\s+/g, ' ');
    window[key] = {
      clear() { outputs.forEach(o => o.remove()); outputs.clear(); },
      next(id, result) {
        if (id !== data.id) return;
        if (pending && result != null) {
          const {el, text} = pending;
          pending = null;
          if (el.isConnected && read(el) === text) {
            const o = document.createElement('span');
            o.dataset.hvTranslation = '';
            o.lang = 'zh';
            o.style.cssText = 'display:block;margin:.3em 0;opacity:.9;line-height:1.55;white-space:normal';
            o._source = text;
            o.textContent = result;
            el.after(o);
            outputs.set(el, o);
          }
        }
        for (const [el,o] of outputs) {
          if (!el.isConnected || !o.isConnected || read(el) !== o._source) {
            o.remove();
            outputs.delete(el);
          }
        }
        if (count >= 500) return;
        const candidates = document.querySelectorAll(blocks);
        for (const el of candidates) {
          if (outputs.has(el) || el.closest(skip) || el.querySelector(skip)) continue;
          if (el.matches('span,a') && el.parentElement?.matches('div,section,article') && !el.parentElement.querySelector('p,li,div,section,article,table,ul,ol,pre,code')) continue;
          if (el.matches('span,a') && el.parentElement?.closest('p,li,h1,h2,h3,h4,h5,h6,td,th,blockquote')) continue;
          if (el.querySelector('p,li,div,section,article,h1,h2,h3,h4,h5,h6,blockquote,table,ul,ol')) continue;
          if (!el.getClientRects().length) continue;
          const text = read(el);
          if (!/[a-z]{2}/i.test(text) || /[一-鿿]/.test(text) || text.length > 4000) continue;
          pending = {el, text};
          count++;
          return text;
        }
        return '';
      }
    };
  }
  return window[key]?.next(data.id, data.result);
}
