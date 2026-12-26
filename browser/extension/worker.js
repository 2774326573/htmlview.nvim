'use strict';
importScripts('controls.js');

const sessions = new Map();
const actions = new Set(['hints','prefix','pick','cancel','input','scroll','cursor','media','find','next','previous','clear','back','forward']);

function safeUrl(text) {
  try {
    const url = new URL(text);
    if (/^https?:$/.test(url.protocol) && !url.username && !url.password) return url.href;
  } catch {}
  return '';
}

function disconnect(s) {
  if (sessions.get(s.id) !== s) return;
  sessions.delete(s.id);
  s.port.disconnect();
}

function post(s, msg) {
  if (sessions.get(s.id) !== s) return;
  try { s.port.postMessage(msg); } catch { disconnect(s); }
}

async function run(s, cmd) {
  if (!s.bound || sessions.get(s.id) !== s || !Number.isInteger(cmd.request)) return;
  const { action, request, value } = cmd;
  try {
    const tab = await chrome.tabs.get(s.id);
    if (tab.windowId !== s.windowId || !safeUrl(tab.url)) throw new Error('unavailable');
    if (action === 'reload') await chrome.tabs.reload(s.id);
    else if (actions.has(action)) {
      // The function and its arguments are packaged locally. Never evaluate script text from the host.
      const [frame] = await chrome.scripting.executeScript({
        target: {tabId: s.id, frameIds: [0]}, world: 'ISOLATED',
        func: htmlviewControl, args: [{action, value}]
      });
      if (!frame || !frame.result) throw new Error('no result');
      const reply = {request};
      for (const name of ['scrollX','scrollY','hints','matches','match','mediaTime','editing','missing','paused','muted']) {
        const v = frame.result[name];
        if (typeof v === 'boolean' || Number.isFinite(v)) reply[name] = v;
      }
      post(s, reply);
    }
  } catch {
    post(s, {request, failed:true});
  }
}

function bind(id, tab, token) {
  const port = chrome.runtime.connectNative('io.htmlview.nvim');
  const s = {id, windowId:tab.windowId, port, bound:false, url:'', queue:Promise.resolve()};
  sessions.set(id, s);
  port.onDisconnect.addListener(() => {
    const error = chrome.runtime.lastError;
    if (error) console.warn('HTMLView native connection:', error.message);
    if (sessions.get(id) === s) sessions.delete(id);
  });
  port.onMessage.addListener(msg => {
    if (msg.bound) {
      s.bound = true;
      if (s.url) post(s, {location:s.url});
      return;
    }
    s.queue = s.queue.then(() => run(s, msg));
  });
  post(s, {bind:token});
}

// Only the short-lived launcher has both the random title and matching URL.
// No scripts run on unrelated tabs, even in the same Chrome profile.
function update(id, change, tab) {
  const s = sessions.get(id);
  if (!s) {
    const match = /^HTMLView-([0-9a-f]{32})$/.exec(tab.title || '');
    if (!match || !tab.url?.startsWith('file:///')) return;
    const launcher = new URL(tab.url);
    if (!launcher.pathname.endsWith('/launch.html') ||
        new URLSearchParams(launcher.hash.slice(1)).get('id') !== match[1]) return;
    bind(id, tab, match[1]);
    return;
  }
  if (tab.windowId !== s.windowId) return disconnect(s);
  if (!change.url && change.status !== 'complete') return;
  const url = safeUrl(tab.url);
  if (url === s.url) return;
  s.url = url;
  if (s.bound) post(s,{location:url});
}
chrome.tabs.onUpdated.addListener(update);
chrome.tabs.query({title: 'HTMLView-*'}).then(tabs => {
  for (const tab of tabs) if (!sessions.has(tab.id)) update(tab.id, {}, tab);
});
for (const event of [chrome.tabs.onRemoved, chrome.tabs.onDetached]) {
  event.addListener(id => { const s = sessions.get(id); if (s) disconnect(s); });
}
