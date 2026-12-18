/* Chat Fusion — one Android app merging Chat On Steroids (its UI design, workspace tools,
 * workers, plans, steps for you, phone notifications, projects) and Codex ChatGPT Web (web
 * model catalog, Harness / Chat only / Zero Risk modes, smoke test), plus phone control
 * through Android accessibility. Both upstream projects are MIT licensed; see NOTICE.md. */
'use strict';
if (!Element.prototype.replaceChildren) {
  Element.prototype.replaceChildren = function (...nodes) { while (this.firstChild) this.removeChild(this.firstChild); this.append(...nodes); };
}

// ================================================================ native bridge
const Native = window.FusionNative;
const pending = new Map();
let seq = 0;
function nativeAsync(method, ...args) {
  return new Promise((resolve) => {
    const cb = 'cb' + (++seq);
    pending.set(cb, resolve);
    try { Native[method](...args, cb); } catch (e) { pending.delete(cb); resolve({ ok: false, error: String(e.message || e) }); }
  });
}
function refreshPermSheets() { if (!ui.sheetOpen) return; const t = $('#sheetTitle').textContent; if (t === 'Permissions') permissionsSheet(); else if (t === 'Termux') termuxSheet(); }
function J(s) { try { return JSON.parse(s); } catch (e) { return { ok: false, error: 'bad json' }; } }
window.Fusion = {
  reply(cb, json) { const r = pending.get(cb); if (r) { pending.delete(cb); r(J(json)); } },
  event(type, json) {
    const d = J(json);
    if (type === 'execOutput') dockAppend(d.id, d.chunk);
    else if (type === 'pageHidden') { if (d.id === 'setup') { ui.signWatch = false; checkSignIn(); } scheduleRender(); }
    else if (type === 'pageGone') onPageGone(d);
    else if (type === 'signedIn') onSignedIn();
    else if (type === 'overlaySend') onOverlaySend(d);
    else if (type === 'partialSpeech') { $('#input').value = d.text; autosize(); voiceCard(d.text); }
    else if (type === 'listening') { if (d.state === 'ready') { ui.listening = true; voiceCard(''); } updateSend(); }
    else if (type === 'spoke') { if (ui.live) liveNext(); }
    else if (type === 'toast') toast(d.text || '');
    else if (type === 'micDenied') toast('Microphone permission is needed for voice');
    else if (type === 'phoneStop') S.chats.filter((c) => c.status === 'running').forEach(stopChat);
    else if (type === 'lowMemory') reapPages(0);
    else if (type === 'mcpCall') onMcpCall(d);
    else if (type === 'tunnelUrl') onTunnelUrl(d);
    else if (type === 'permsChanged') { refreshPermSheets(); }
    else if (type === 'shizukuPermission') { toast(d.granted ? 'Shizuku allowed' : (d.error || 'Shizuku permission denied')); shizukuState(); if (ui.sheetOpen) shizukuSheet(); }
    else if (type === 'persistentStopped') { S.settings.persistent = false; save(); }
    else if (type === 'resume') { refreshPhone(); scheduleRender(); refreshPermSheets(); }
  },
  back() {
    if (!$('#popover').classList.contains('hidden')) { closePopover(); return true; }
    if (ui.sheetOpen) { closeSheet(); return true; }
    if (ui.drawerOpen) { toggleDrawer(false); return true; }
    return false;
  },
};
const page = {
  call(id, expr) { return nativeAsync('pageCall', id, expr); },
  status(id) { return page.call(id, '__fusion.status()'); },
  send(id, text) { return page.call(id, '__fusion.send(' + JSON.stringify(text) + ')'); },
  resend(id, text, users) { return page.call(id, '__fusion.resend(' + JSON.stringify(text) + ',' + (users | 0) + ')'); },
  stop(id) { return page.call(id, '__fusion.stop()'); },
  smoke(id) { return page.call(id, '__fusion.smoke()'); },
  selectModel(id, m, e) { return page.call(id, '__fusion.selectModel(' + JSON.stringify(m) + ',' + JSON.stringify(e || '') + ')'); },
  attach(id, images) { return nativeAsync('pageAttach', id, JSON.stringify(images)); },
  load(id, url) { Native.pageLoad(id, url); },
  show(id, title) { Native.pageShow(id, title || 'ChatGPT'); },
  close(id) { Native.pageClose(id); },
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ================================================================ catalog
// Web models as Codex ChatGPT Web lists them; availability depends on the account.
// Matches ChatGPT's fast model row ("Instant", "GPT-5 Instant", "Auto"/"Fast" on some plans).
const INSTANT_RE = '^((gpt[-\\s]?[\\d.]+\\s+)?instant|instant\\b.*|fast|auto)$';
const MODELS = [
  { id: 'current', label: "ChatGPT's choice", short: 'ChatGPT', group: 'Default', efforts: [], pattern: '' },
  { id: 'instant', label: 'Instant', short: 'Instant', group: 'Default', efforts: [], pattern: INSTANT_RE },
  { id: 'luna', label: 'GPT-5.6 Luna', short: 'Luna', group: 'Free / Go', efforts: ['Default', 'Think'], pattern: '^(GPT[-\\s]?5\\.6\\s+)?Luna$' },
  { id: 'sol62', label: 'GPT-6.2 Sol', short: 'GPT-6.2', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^((GPT[-\\s]?)?6\\.2(\\s+Sol)?|Latest)$' },
  { id: 'sol6', label: 'GPT-6 Sol', short: 'GPT-6', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^(GPT[-\\s]?)?6(\\s+Sol)?$' },
  { id: 'sol56', label: 'GPT-5.6 Sol', short: 'GPT-5.6', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^GPT[-\\s]?5\\.6(\\s+Sol)?$' },
  { id: 'pro6', label: 'GPT-6 Pro', short: 'GPT-6 Pro', group: 'Pro', efforts: [], pattern: '^(GPT[-\\s]?)?6(\\s+Astra)?\\s+Pro$' },
  { id: 'pro56', label: 'GPT-5.6 Pro', short: 'GPT-5.6 Pro', group: 'Pro', efforts: [], pattern: '^GPT[-\\s]?5\\.6(\\s+Sol)?\\s+Pro$' },
];
const MODES = {
  full: { label: 'Harness', icon: 'ph-lightning', desc: 'ChatGPT works on your project and phone through this app: files, commands, plans, workers and phone control.' },
  browser: { label: 'Chat only', icon: 'ph-chat-circle', desc: 'Plain ChatGPT. No tools are offered.' },
  zero: { label: 'Zero Risk', icon: 'ph-shield-check', desc: 'The app never operates the ChatGPT page. It copies each prompt; you paste and send it yourself, then paste the reply back.' },
};
const CONTEXT_TOKENS = 196000;

// ================================================================ state
const DEFAULT_SETTINGS = {
  mode: 'full', model: 'current', effort: '', autoInstant: true, temporaryChats: false, theme: 'dark',
  perm: { read: true, write: 'ask', exec: 'ask', readOnly: false, workers: true, finish: true, phoneSee: 'ask', phoneAct: 'ask', files: 'ask', theme: true, makeTools: true },
  persistent: false, checkinMin: 0, mcp: { on: false, port: 8765 }, customTheme: null, customTools: [],
  chatsAtOnce: 2, maxRounds: 0, goalRounds: 8,
  push: { local: true, ntfy: false, ntfyServer: 'https://ntfy.sh', ntfyTopic: '', telegram: false, telegramChat: '', includeContent: false },
};
let S = load();
const ui = { sheetOpen: false, drawerOpen: false, search: '', openGroups: new Set(), openItems: new Set(), planCollapsed: false, images: [], phone: { enabled: false } };
const runtime = {};
function load() {
  const raw = Native.kvGet('state');
  const s = raw ? J(raw) : {};
  s.settings = Object.assign({}, DEFAULT_SETTINGS, s.settings || {});
  s.settings.perm = Object.assign({}, DEFAULT_SETTINGS.perm, (s.settings || {}).perm || {});
  s.settings.push = Object.assign({}, DEFAULT_SETTINGS.push, (s.settings || {}).push || {});
  s.projects = s.projects || [{ id: 'scratch', name: 'Scratch', folder: 'projects/scratch', related: [] }];
  s.chats = s.chats || [];
  s.setup = s.setup || {};
  // Instant only appears in ChatGPT's picker once the usage limit is reached, so the default is
  // ChatGPT's current model; the app switches to Instant itself when it sees the limit.
  if (!s.setup.unlimitedRounds) { s.setup.unlimitedRounds = true; s.settings.maxRounds = 0; }
  if (!s.setup.currentDefault) {
    s.setup.currentDefault = true;
    if (s.settings.model === 'instant') s.settings.model = 'current';
    s.settings.effort = '';
    for (const c of s.chats || []) if (c.model === 'instant' && !c.limitSwitched) c.model = 'current';
  }
  return s;
}
let saveTimer = null;
function save() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    for (const c of S.chats) if (c.items.length > 300) c.items = c.items.slice(-300);
    Native.kvSet('state', JSON.stringify(S));
  }, 800);
}
const uid = () => Math.random().toString(36).slice(2, 9);
const chatById = (id) => S.chats.find((c) => c.id === id);
const projectById = (id) => S.projects.find((p) => p.id === id) || S.projects[0];
const current = () => chatById(S.current);
function newChat(opts = {}) {
  const c = {
    id: uid(), title: opts.title || 'New chat', projectId: opts.projectId || (current() || {}).projectId || S.projects[0].id,
    created: Date.now(), updated: Date.now(), mode: opts.mode || S.settings.mode, model: opts.model || S.settings.model,
    effort: opts.effort != null ? opts.effort : S.settings.effort, items: [], status: 'idle', parent: opts.parent || null,
    workerName: opts.workerName || null, primed: false, started: false, pinned: false, goal: false, rounds: 0, plan: null, url: '',
  };
  Native.mkdir(projectById(c.projectId).folder);
  S.chats.unshift(c);
  save();
  return c;
}
function push(chat, item) { item.id = item.id || uid(); item.t = Date.now(); chat.items.push(item); touch(chat); return item; }
function touch(chat) { chat.updated = Date.now(); save(); if (chat.id === S.current || chat.parent === S.current) scheduleRender(); else scheduleDrawer(); }

// ================================================================ harness protocol
function phoneOn() { return ui.phone.enabled && (S.settings.perm.phoneSee !== 'off' || S.settings.perm.phoneAct !== 'off'); }
function toolList(chat) {
  const p = S.settings.perm, t = [];
  if (p.read) t.push('read {path, from?, to?} — read a file or list a folder', 'find {path?, name?, text?} — find files by glob name and/or regex text');
  if (!p.readOnly && p.write !== 'off') t.push('write {path, content} — create or replace a file', 'edit {path, old, new} — replace text that occurs exactly once');
  if (!p.readOnly && p.exec !== 'off') t.push('exec {command, cwd?, timeout?} — run a shell command (Android /system/bin/sh and toybox; no root)');
  t.push('ask_user_to_run {command, cwd?, purpose, expect} — hand the user a step only they can do; you get their reply',
    'update_plan {steps:[{text, status: pending|in_progress|completed}]} — show or refresh the task plan');
  if (p.workers && !chat.parent) t.push('agents {action: spawn|send|read|list, name?, task?, message?} — parallel workers, each with its own ChatGPT chat');
  if (phoneOn()) {
    if (p.phoneSee !== 'off') t.push('phone_observe {screenshot?: true, max_nodes?: 250} — read what is on the phone screen: a list of on-screen elements with bounds [left,top,right,bottom], and a screenshot attached to the next message',
      'phone_list_apps {} — installed apps');
    if (p.phoneAct !== 'off') t.push('phone_tap {x, y} or {text} — tap a point (view coordinates, 720 px wide like the screenshot) or the element showing that text',
      'phone_long_press {x, y}', 'phone_swipe {x1, y1, x2, y2, ms?} — swipe/scroll', 'phone_type {text, append?: false, enter?: false} — type into the focused field',
      'phone_key {key: back|home|recents|notifications|quick_settings|enter}', 'phone_open_app {name} — open an app by name or package; "Chat Fusion" returns to this app',
      'phone_wait {ms} — wait up to 10000 ms for the screen to settle',
      'phone_double_tap {x, y}', 'phone_drag {x1, y1, x2, y2, hold_ms?: 600, ms?: 500} — press, hold, then move (drag and drop, sliders, rearranging)',
      'phone_sequence {steps: [{tool:"phone_tap",...}, ...], delay_ms?: 300} — run up to 20 phone actions in a row, stopping at the first failure');
    if (p.phoneSee !== 'off') t.push('phone_find {text, limit?: 10} — find on-screen elements by text, description or id; returns bounds and center',
      'phone_wait_for {text, gone?: false, timeout_ms?: 8000} — wait until an element with that text appears (or disappears)',
      'phone_state {} — foreground app, screen size, orientation, battery, network, free storage');
  }
  if (p.files !== 'off' && sdOn()) t.push('phone_files {action: list|read|write|mkdir|move|search|info|delete, path, content?, to?, name?, text?} — the phone\'s shared storage (/sdcard: Download, Documents, DCIM…). search takes a glob name and/or regex text. delete always asks the user.');
  if (p.theme) t.push('theme_set {accent: "#hex", page?: "#hex", text?: neutral|soft|tinted|accent, bubble?: card|accent|solid, particles?: {type: dots|snow|bubbles|stars|confetti|rain|fireflies|none, amount?: low|medium|high, speed?: slow|normal|fast}, name?, vars?: {"--r-md": "18px", …}} — restyle this app. Give ONE accent colour (optionally a background); the app builds a full matching palette (text, cards, bubbles, buttons) for dark and light mode and rejects anything hard to read. Solid colours only, no gradients or glow',
    'theme_get {} — current theme variables', 'theme_reset {} — back to the default look');
  if (typeof builderToolLines === 'function') t.push(...builderToolLines());
  if (p.finish) t.push('session_finish {summary} — say the task is complete');
  return t;
}
function preamble(chat) {
  const proj = projectById(chat.projectId);
  const rel = (proj.related || []).length ? '\nRelated folders (context only, read-only): ' + proj.related.join(', ') : '';
  const phone = phoneOn();
  return [
    '# Chat Fusion — operating instructions',
    'You are connected to the user\'s Android phone through Chat Fusion, an app that runs real tools for you. You are NOT limited to text: you can read and write files, run shell commands' + (phone ? ', SEE the phone screen (screenshots + a list of on-screen elements) and CONTROL the phone (tap, swipe, type, press keys, open apps)' : '') + '. Never say you cannot see the screen or cannot act — use the tools.',
    '',
    '## How to call tools',
    '- Reply with one or more fenced code blocks tagged `fusion-tool`, each holding exactly ONE JSON object with a "tool" field. Example:',
    '```fusion-tool\n{"tool":"read","path":"' + proj.folder + '/README.md"}\n```',
    '- After the tool blocks, STOP and wait. The app runs them in order and replies with `fusion-result` blocks (and screenshots as attached images).',
    '- Up to 8 calls per message. Use plain JSON: double quotes, no comments, no trailing commas.',
    '- When you need no tool, just answer normally.',
    '',
    '## Tools',
    ...toolList(chat).map((s) => '- ' + s),
    '',
    '## Workspace',
    '- Project folder: ' + proj.folder + ' (paths are relative to the app workspace; stay inside this project).' + rel,
    '- Commands run in Android\'s /system/bin/sh with toybox as the app\'s sandbox user: no root, no python/node/git by default. For things only the user can run (e.g. in Termux), use ask_user_to_run.',
    '- exec times out after 120 s unless you pass "timeout" (max 600) and has no stdin, so never run interactive commands. Never scan / or /proc: search the project, or /sdcard with phone_files {"action":"search"}. Use "find DIR -xdev -type f" with a narrow DIR, and print progress.',
    phone ? [
      '',
      '## Phone control',
      '- Coordinates are in "view space": the screen scaled to 720 px wide, the same size as the screenshots. Element bounds are [left, top, right, bottom]; tap the CENTER of an element.',
      '- Loop: phone_observe → decide → act (phone_tap / phone_type / phone_swipe / phone_key / phone_open_app) → phone_observe again to confirm. Prefer phone_tap {"text": "..."} when the element has visible text.',
      '- To scroll down, swipe up (e.g. {"tool":"phone_swipe","x1":360,"y1":1100,"x2":360,"y2":400}). Use phone_wait after opening apps or loading pages.',
      '- Each tap shows a ring on the user\'s screen so they can follow along. Keep actions purposeful and explain briefly what you are doing.',
      '- NEVER type passwords, payment details or one-time codes, and never confirm purchases, payments, deletions or messages to other people without the user asking for that exact action. Hand sensitive steps to the user with ask_user_to_run.',
      '- Messages may arrive from a floating bubble with a screenshot of what the user is looking at: answer about that screen, and act on it when asked.',
    ].join('\n') : '',
    '',
    '## Working style',
    '- For multi-step work, call update_plan first and keep it updated (pending / in_progress / completed).',
    chat.parent ? '- You are worker "' + chat.workerName + '". Do only your task, then call session_finish with a concise result.' : '- When the whole task is done, call session_finish with a short summary.',
    '- The user approves actions when their settings ask for it. A denied call is final — do not retry it another way.',
    '- Be concise in chat; put the work in the tools.',
  ].filter((x) => x != null).join('\n').replace(/\n{3,}/g, '\n\n');
}
// Sent with every later message so ChatGPT keeps using the tools instead of saying it can't.
function reminder(chat, shots) {
  const names = toolList(chat).map((t) => t.split(' ')[0]).join(', ');
  return '[Chat Fusion: you are connected to my Android phone and project through this app. Call tools with ```fusion-tool``` JSON blocks as in the first message. Tools: ' + names + '.' +
    (shots ? ' A screenshot of my screen is attached.' : '') +
    (phoneOn() ? ' To see my screen, call phone_observe — never say you cannot see it.' : '') + ']';
}
function cleanReply(t) { return stripToolText(String(t || '').replace(/```fusion-(tool|result)[\s\S]*?(```|$)/g, '')); }
function parseTools(msg) {
  const calls = [];
  const tryAdd = (txt) => {
    const s = String(txt || '').trim();
    if (!s.startsWith('{')) return;
    try { const o = JSON.parse(s); if (o && typeof o.tool === 'string') calls.push(o); } catch (e) { /* not a call */ }
  };
  for (const c of (msg.code || [])) if (!c.lang || /fusion|tool|json/i.test(c.lang)) tryAdd(c.text);
  if (!calls.length) { const re = /```fusion-tool\s*\n([\s\S]*?)```/g; let m; while ((m = re.exec(msg.text || ''))) tryAdd(m[1]); }
  // Some ChatGPT layouts render code blocks without <pre>, so the reply arrives as plain text
  // ("fusion-tool" then the JSON). Pull every top-level {"tool": …} object out of the text.
  if (!calls.length) for (const span of jsonSpans(msg.text || '')) tryAdd(span.text);
  return calls;
}
// Balanced, string-aware scan for top-level JSON objects that contain a "tool" key.
function jsonSpans(t) {
  const out = [];
  for (let i = 0; i < t.length; i++) {
    if (t[i] !== '{') continue;
    let depth = 0, inStr = false, esc = false, j = i;
    for (; j < t.length; j++) {
      const ch = t[j];
      if (inStr) { if (esc) esc = false; else if (ch === '\\') esc = true; else if (ch === '"') inStr = false; continue; }
      if (ch === '"') inStr = true; else if (ch === '{') depth++; else if (ch === '}' && --depth === 0) break;
    }
    if (depth !== 0) break;
    const text = t.slice(i, j + 1);
    if (/"tool"\s*:/.test(text)) { out.push({ start: i, end: j + 1, text }); i = j; }
  }
  return out;
}
// Removes tool calls from displayed text, fenced or not.
function stripToolText(t) {
  // Whole fenced tool blocks first, so no empty ``` fence is left behind; then unfenced calls.
  let s = String(t || '').replace(/```fusion-(tool|result)[^\n]*\n[\s\S]*?(```|$)/g, '');
  const spans = jsonSpans(s).reverse();
  for (const sp of spans) { let a = sp.start; const pre = s.slice(Math.max(0, a - 20), a); const m = pre.match(/fusion-tool\s*$/); if (m) a -= m[0].length; s = s.slice(0, a) + s.slice(sp.end); }
  return s.replace(/```fusion-(tool|result)\s*```/g, '').replace(/\n{3,}/g, '\n\n').trim();
}
function clipText(s, n) { s = String(s == null ? '' : s); return s.length > n ? s.slice(0, n) + '\n…[' + (s.length - n) + ' more chars cut]' : s; }
function inProject(chat, p) {
  const proj = projectById(chat.projectId);
  let path = String(p || '').replace(/^\/+/, '');
  if (!path || path === '.') return proj.folder;
  if (!path.startsWith(proj.folder) && !(proj.related || []).some((r) => path.startsWith(r))) path = proj.folder + '/' + path;
  return path;
}
const lines = (s) => (String(s || '').match(/\n/g) || []).length + (s ? 1 : 0);

// ================================================================ tools
function rtOf(chat) { return runtime[chat.id] || (runtime[chat.id] = { abort: false, approvals: {}, steer: [] }); }
async function approve(chat, card, what, phone) {
  const rt = rtOf(chat);
  if (phone && document.visibilityState !== 'visible') {
    // The person is looking at another app: ask on the phone-control bar over it.
    card.approval = what; card.status = 'Waiting for you'; touch(chat);
    const r = await nativeAsync('phoneAsk', what);
    delete card.approval;
    return !!r.allowed;
  }
  const answer = new Promise((resolve) => { rt.approvals[card.id] = resolve; });
  card.approval = what; card.status = 'Waiting for you'; touch(chat);
  notifyAll(chat, 'needs you', what);
  const ok = await answer;
  delete rt.approvals[card.id];
  delete card.approval;
  return ok;
}
async function runTool(chat, call) {
  const p = S.settings.perm, t = call.tool;
  const card = push(chat, { kind: 'tool', tool: t, args: call, state: 'run', status: 'Running', started: Date.now() });
  const done = (res, extra) => {
    card.state = res.ok === false ? 'err' : 'ok';
    card.status = res.ok === false ? (res.error || 'Failed') : 'Done';
    card.ms = Date.now() - card.started;
    Object.assign(card, extra || {});
    card.result = clipText(typeof res === 'string' ? res : JSON.stringify(res, null, 1), 6000);
    touch(chat);
    return res;
  };
  const deny = (msg) => done({ ok: false, error: msg });
  try {
    const ex = typeof extraTool === 'function' ? await extraTool(chat, card, call) : undefined;
    if (ex !== undefined) return done(ex, ex && ex.ms != null ? { meta: ex.ms + ' ms' } : undefined);
    switch (t) {
      case 'read': case 'list': {
        if (!p.read) return deny('Read permission is off');
        const r = J(t === 'list' || !call.path ? Native.list(inProject(chat, call.path)) : Native.read(inProject(chat, call.path), call.from | 0, call.to | 0));
        return done(r, { meta: r.entries ? r.entries.length + ' entries' : call.from ? 'lines ' + call.from + '–' + (call.to || 'end') : r.text != null ? lines(r.text) + ' lines' : '' });
      }
      case 'find': {
        if (!p.read) return deny('Read permission is off');
        const r = J(Native.find(inProject(chat, call.path), call.name || '', call.text || ''));
        return done(r, { meta: (r.matches || []).length + ' matches' });
      }
      case 'write': case 'edit': {
        if (p.readOnly || p.write === 'off') return deny('Writing is turned off in Settings');
        const path = inProject(chat, call.path);
        if (p.write === 'ask' && !rtOf(chat).allowWrite && !(await approve(chat, card, (t === 'write' ? 'Write ' : 'Edit ') + path)))
          return deny('The user denied this change');
        card.state = 'run'; card.status = 'Running';
        const r = J(t === 'write' ? Native.write(path, String(call.content || '')) : Native.edit(path, String(call.old || ''), String(call.new || '')));
        return done(r, { add: t === 'write' ? lines(call.content) : lines(call.new), del: t === 'write' ? 0 : lines(call.old) });
      }
      case 'exec': {
        if (p.readOnly || p.exec === 'off') return deny('Commands are turned off in Settings');
        const cwd = inProject(chat, call.cwd);
        if (p.exec === 'ask' && !rtOf(chat).allowExec && !(await approve(chat, card, String(call.command))))
          return deny('The user denied this command');
        card.state = 'run'; card.status = 'Running'; touch(chat);
        const cb = 'cb' + (++seq);
        openDock(cb, call.command);
        const res = await new Promise((resolve) => { pending.set(cb, resolve); Native.exec(cwd, String(call.command), call.timeout | 0 || 120, cb); });
        dockDone(cb, res);
        if (res.output != null) res.output = clipText(res.output, 12000);
        if (res.timedOut) res.note = 'Timed out after ' + (call.timeout | 0 || 120) + ' s and was stopped. Use a narrower path or a larger "timeout".';
        return done(res, { exit: res.exitCode });
      }
      case 'ask_user_to_run': {
        const answer = new Promise((resolve) => { rtOf(chat).approvals[card.id] = resolve; });
        card.kind = 'step'; card.state = 'wait'; card.status = 'Waiting for you';
        notifyAll(chat, 'needs you', 'A step for you: ' + call.command);
        touch(chat);
        const a = await answer;
        delete rtOf(chat).approvals[card.id];
        return done(a === false ? { ok: false, skipped: true } : { ok: true, done: true, userNote: a === true ? '' : a });
      }
      case 'update_plan': {
        chat.plan = (call.steps || []).slice(0, 30).map((s) => ({ text: String(s.text || ''), status: s.status || 'pending' }));
        chat.items = chat.items.filter((i) => i !== card);
        touch(chat);
        return { ok: true };
      }
      case 'agents': return done(await agentsTool(chat, call));
      case 'session_finish': chat.finished = String(call.summary || 'Finished'); return done({ ok: true });
      default:
        if (t.startsWith('phone_')) return done(...(await phoneTool(chat, card, call)));
        return deny('Unknown tool ' + t);
    }
  } catch (e) {
    return deny(String(e && e.message || e));
  }
}

// ---- phone control tools
async function phoneTool(chat, card, call) {
  const p = S.settings.perm, t = call.tool;
  refreshPhone();
  if (!ui.phone.enabled) return [{ ok: false, error: 'Phone control is off. The user must turn on Chat Fusion in Android Settings → Accessibility.' }];
  const see = ['phone_observe', 'phone_list_apps', 'phone_wait', 'phone_find', 'phone_wait_for', 'phone_state'].includes(t);
  const level = see ? p.phoneSee : p.phoneAct;
  if (level === 'off') return [{ ok: false, error: (see ? 'Seeing the screen' : 'Acting on the phone') + ' is turned off in Settings' }];
  const rt = rtOf(chat);
  const what = describePhone(call);
  if (level === 'ask' && !(see ? rt.allowSee : rt.allowAct) && !(await approve(chat, card, what, true)))
    return [{ ok: false, error: 'The user denied this' }];
  card.state = 'run'; card.status = 'Running'; touch(chat);
  Native.phoneBar('Chat Fusion · ' + what);
  return phoneExec(chat, call);
}
async function phoneExec(chat, call) {
  const t = call.tool;
  switch (t) {
    case 'phone_observe': {
      const tree = await nativeAsync('phoneObserve', Math.min(600, call.max_nodes | 0 || 250));
      let shot = null;
      if (call.screenshot !== false) {
        shot = await nativeAsync('phoneScreenshot');
        if (shot.ok) (chat.outImages = chat.outImages || []).push({ id: shot.image, thumb: shot.thumb });
      }
      const res = { ok: tree.ok !== false, app: tree.app, view: tree.view, screen: tree.ok === false ? tree.error : compactTree(tree.nodes || []),
        screenshot: shot ? (shot.ok ? 'attached to this message (' + shot.width + '×' + shot.height + ')' : shot.error) : 'not requested' };
      return [res, { meta: (tree.nodes || []).length + ' elements' + (tree.app ? ' · ' + tree.app : ''), shot: shot && shot.ok ? shot.thumb : null }];
    }
    case 'phone_list_apps': { const r = await nativeAsync('phoneListApps'); return [r, { meta: (r.apps || []).length + ' apps' }]; }
    case 'phone_wait': await sleep(Math.max(100, Math.min(10000, call.ms | 0 || 1000))); return [{ ok: true }];
    case 'phone_tap':
      if (call.text) return [await nativeAsync('phoneClickText', String(call.text))];
      return [await nativeAsync('phoneTap', +call.x || 0, +call.y || 0, 60)];
    case 'phone_long_press': return [await nativeAsync('phoneTap', +call.x || 0, +call.y || 0, 700)];
    case 'phone_swipe': return [await nativeAsync('phoneSwipe', +call.x1 || 0, +call.y1 || 0, +call.x2 || 0, +call.y2 || 0, call.ms | 0 || 350)];
    case 'phone_type': return [await nativeAsync('phoneType', String(call.text || ''), !!call.append, !!call.enter)];
    case 'phone_key': return [await nativeAsync('phoneKey', String(call.key || ''))];
    case 'phone_open_app': return [await nativeAsync('phoneOpenApp', String(call.name || call.package || ''))];
    case 'phone_double_tap': return [await nativeAsync('phoneDoubleTap', +call.x || 0, +call.y || 0)];
    case 'phone_drag': return [await nativeAsync('phoneDrag', +call.x1 || 0, +call.y1 || 0, +call.x2 || 0, +call.y2 || 0, call.hold_ms | 0 || 600, call.ms | 0 || 500)];
    case 'phone_find': { const r = await nativeAsync('phoneFind', String(call.text || call.query || ''), call.limit | 0 || 10); return [r, { meta: (r.count || 0) + ' matches' }]; }
    case 'phone_wait_for': { const r = await nativeAsync('phoneWaitFor', String(call.text || ''), !!call.gone, call.timeout_ms | 0 || 8000); return [r, { meta: r.ms != null ? r.ms + ' ms' : '' }]; }
    case 'phone_state': { const r = await nativeAsync('phoneState'); return [r, { meta: (r.app || '') + (r.battery ? ' · ' + r.battery.percent + '%' : '') }]; }
    case 'phone_sequence': {
      const steps = Array.isArray(call.steps) ? call.steps.slice(0, 20) : [];
      const out = [], t0 = Date.now();
      for (let i = 0; i < steps.length; i++) {
        const st = steps[i] || {};
        if (!String(st.tool || '').startsWith('phone_') || st.tool === 'phone_sequence') { out.push({ ok: false, error: 'step ' + i + ': only phone_* tools' }); break; }
        if (rtOf(chat).abort) { out.push({ ok: false, error: 'Stopped' }); break; }
        Native.phoneBar('Chat Fusion · ' + (i + 1) + '/' + steps.length + ' · ' + describePhone(st));
        const [r] = await phoneExec(chat, st);
        out.push(Object.assign({ step: i, tool: st.tool }, r));
        if (r.ok === false) break;
        if (i < steps.length - 1) await sleep(Math.max(0, Math.min(3000, call.delay_ms == null ? 300 : call.delay_ms | 0)));
      }
      const ok = out.length === steps.length && out.every((r) => r.ok !== false);
      return [{ ok, ran: out.length, of: steps.length, results: out, ms: Date.now() - t0 }, { meta: out.length + '/' + steps.length + ' steps · ' + (Date.now() - t0) + ' ms' }];
    }
    default: return [{ ok: false, error: 'Unknown phone tool ' + t }];
  }
}
function describePhone(c) {
  switch (c.tool) {
    case 'phone_observe': return 'Look at the screen' + (c.screenshot === false ? '' : ' and take a screenshot');
    case 'phone_list_apps': return 'List installed apps';
    case 'phone_wait': return 'Wait ' + (c.ms || 1000) + ' ms';
    case 'phone_tap': return c.text ? 'Tap “' + c.text + '”' : 'Tap at ' + c.x + ', ' + c.y;
    case 'phone_long_press': return 'Long-press at ' + c.x + ', ' + c.y;
    case 'phone_swipe': return 'Swipe ' + c.x1 + ',' + c.y1 + ' → ' + c.x2 + ',' + c.y2;
    case 'phone_type': return 'Type “' + clipText(c.text, 60) + '”' + (c.enter ? ' and press Enter' : '');
    case 'phone_key': return 'Press ' + c.key;
    case 'phone_open_app': return 'Open ' + (c.name || c.package);
    case 'phone_double_tap': return 'Double-tap at ' + c.x + ', ' + c.y;
    case 'phone_drag': return 'Drag ' + c.x1 + ',' + c.y1 + ' → ' + c.x2 + ',' + c.y2;
    case 'phone_find': return 'Find “' + (c.text || c.query) + '” on screen';
    case 'phone_wait_for': return 'Wait for “' + c.text + '”' + (c.gone ? ' to go away' : '');
    case 'phone_state': return 'Check phone state';
    case 'phone_sequence': return (Array.isArray(c.steps) ? c.steps.length : 0) + ' phone actions: ' + (c.steps || []).slice(0, 4).map((x) => describePhone(x || {})).join(', ');
    default: return c.tool;
  }
}
function compactTree(nodes) {
  return nodes.map((n) => '[' + n.i + '] ' + '  '.repeat(Math.min(n.d, 8)) + n.cls + (n.text ? ' "' + n.text + '"' : '') + (n.desc ? ' (' + n.desc + ')' : '') +
    (n.id ? ' #' + n.id : '') + ' ' + n.b.join(',') + (n.click ? ' click' : '') + (n.edit ? ' edit' : '') + (n.scroll ? ' scroll' : '') +
    (n.checked != null ? (n.checked ? ' checked' : ' unchecked') : '') + (n.focus ? ' focused' : '')).join('\n');
}
function refreshPhone() { ui.phone = J(Native.phoneStatus()) || { enabled: false }; }

async function agentsTool(chat, call) {
  if (!S.settings.perm.workers) return { ok: false, error: 'Workers are off' };
  const workers = S.chats.filter((c) => c.parent === chat.id);
  const byName = (n) => workers.find((w) => w.workerName === n);
  const summary = (w) => ({ name: w.workerName, status: w.status, result: w.finished || lastAssistant(w) || '' });
  switch (call.action) {
    case 'list': return { ok: true, workers: workers.map(summary) };
    case 'spawn': {
      const name = String(call.name || 'worker-' + (workers.length + 1));
      if (byName(name)) return { ok: false, error: 'A worker named ' + name + ' exists; use send' };
      if (workers.filter((w) => w.status === 'running').length >= Native.pageLimit() - 1) return { ok: false, error: 'Too many workers running' };
      const w = newChat({ title: name, parent: chat.id, workerName: name, projectId: chat.projectId, mode: 'full', model: chat.model, effort: chat.effort });
      push(chat, { kind: 'worker', name, task: String(call.task || ''), workerId: w.id });
      startTurn(w, String(call.task || ''));
      return { ok: true, started: name };
    }
    case 'send': {
      const w = byName(call.name);
      if (!w) return { ok: false, error: 'No worker ' + call.name };
      if (w.status === 'running') { rtOf(w).steer.push(String(call.message || '')); return { ok: true, queued: true }; }
      startTurn(w, String(call.message || ''));
      return { ok: true, sent: true };
    }
    case 'read': {
      const w = byName(call.name);
      if (!w) return { ok: false, error: 'No worker ' + call.name };
      return Object.assign({ ok: true }, summary(w), { result: clipText(summary(w).result, 8000) });
    }
    default: return { ok: false, error: 'action must be spawn, send, read or list' };
  }
}
function lastAssistant(chat) { for (let i = chat.items.length - 1; i >= 0; i--) if (chat.items[i].kind === 'assistant') return chat.items[i].text; return ''; }

// ================================================================ turn engine
const pageOf = (chat) => 'chat-' + chat.id;
function newChatUrl() { return 'https://chatgpt.com/' + (S.settings.temporaryChats ? '?temporary-chat=true' : ''); }

async function waitSlot(chat) {
  const busy = () => S.chats.filter((c) => c !== chat && c.status === 'running').length;
  if (busy() < S.settings.chatsAtOnce) return;
  chat.status = 'queued'; touch(chat);
  while (busy() >= S.settings.chatsAtOnce && !rtOf(chat).abort) await sleep(1000);
}
async function ensureReady(chat) {
  const id = pageOf(chat);
  for (let i = 0; i < 75; i++) {
    const st = await page.status(id);
    if (st.ok && st.composer) { if (/\/c\//.test(st.url || '')) chat.url = st.url; if (st.model) S.setup.pageModel = st.model.split('\n')[0].slice(0, 24); return st; }
    if (st.ok && i > 10 && !st.composer && /auth|login|log-in/.test(st.url || '')) break;
    await sleep(800);
  }
  if (!hasSession()) { S.setup.signedIn = false; save(); scheduleRender(); }
  throw new Error(hasSession() ? 'Signed in, but ChatGPT\'s message box was not found. The page may still be loading or have changed: open the ChatGPT page from the chat menu to check.'
    : 'ChatGPT is not signed in. Tap the dot next to Settings to sign in.');
}
function startTurn(chat, text, images) { runTurn(chat, text, images || []).catch((e) => failChat(chat, e)); }
function failChat(chat, e) {
  chat.status = 'error';
  const u = lastUser(chat); if (u && !u.ended) u.ended = Date.now();
  push(chat, { kind: 'note', text: String(e && e.message || e), error: true });
  notifyAll(chat, 'failed', String(e && e.message || e));
  phoneBarDone();
  if (chat.fromBubble) { Native.bubbleReply(String(e && e.message || e), 'error'); chat.fromBubble = false; }
}
function lastUser(chat) { for (let i = chat.items.length - 1; i >= 0; i--) if (chat.items[i].kind === 'user') return chat.items[i]; return null; }

async function openPage(chat) {
  if (chat.pageOpen) return;
  if (chat.started && chat.url) page.load(pageOf(chat), chat.url);
  else {
    if (chat.started) { chat.started = false; chat.primed = false; push(chat, { kind: 'note', text: 'The earlier ChatGPT conversation was temporary or closed, so this continues in a new one.' }); }
    page.load(pageOf(chat), newChatUrl());
  }
  chat.pageOpen = true;
  await sleep(1200);
}

async function runTurn(chat, text, images) {
  const rt = rtOf(chat);
  rt.abort = false;
  if (chat.mode === 'zero') return zeroRiskPrepare(chat, text);
  const u = push(chat, { kind: 'user', text, images: images.map((i) => ({ id: i.id, thumb: i.thumb, name: i.name })), started: Date.now() });
  if (chat.title === 'New chat') chat.title = text.split('\n')[0].slice(0, 48) || 'Screenshot';
  await waitSlot(chat);
  chat.status = 'running'; chat.finished = null; chat.rounds = 0; touch(chat);
  await openPage(chat);
  await ensureReady(chat);
  if (!chat.started) {
    chat.started = true;
    const m = findModel(chat.model);
    if (m && m.id !== 'current') {
      // A chat moved to Instant by an earlier limit only checks for a real Instant row: if it is
      // gone, the usage is back (no fastest-effort stand-in).
      const recheck = m.id === 'instant' && !!chat.limitSwitched;
      let res = await pickOn(chat, m, chat.effort, recheck);
      if (res.status === 'skipped') { await sleep(2000); res = await pickOn(chat, m, chat.effort, recheck); }
      if (res.status !== 'selected' && res.status !== 'partial' && m.id === 'instant' && chat.limitSwitched) {
        // Instant only shows while the limit lasts: if it's gone, the usage is back.
        chat.model = 'current'; chat.limitSwitched = null;
        push(chat, { kind: 'note', text: 'Your ChatGPT usage is back — using ChatGPT\'s model again.' });
      } else if (res.status !== 'selected' && res.status !== 'partial') {
        if (S.settings.autoInstant && m.id !== 'instant') {
          const r2 = await pickOn(chat, findModel('instant'), '');
          push(chat, { kind: 'note', text: m.label + ' isn\'t available right now (' + (res.reason || res.status) + ')' + (r2.status === 'selected' ? ' — using Instant.' : '. Using ChatGPT\'s current model.') });
        } else push(chat, { kind: 'note', text: m.label + ' not selected (' + (res.reason || res.status) + '). Using ChatGPT\'s current model.' });
      }
      else if (res.via && /fastest effort/.test(res.via)) push(chat, { kind: 'note', text: 'No "Instant" option here, so using the ' + res.via.replace(/^fastest effort /, 'fastest setting ') + '.' });
    }
  }
  let payload = text;
  if (chat.mode === 'full' && !chat.primed) { payload = preamble(chat) + '\n\n---\nTask:\n' + text; chat.primed = true; }
  else if (chat.mode === 'full') payload = text + '\n\n' + reminder(chat, images.length);
  else if (images.length) payload = text;
  let outImages = images.map((i) => i.id);
  let goalLeft = chat.goal ? S.settings.goalRounds : 0;
  for (;;) {
    const reply = await sendAndWait(chat, payload, outImages);
    outImages = [];
    if (rt.abort) break;
    const calls = chat.mode === 'full' ? parseTools(reply) : [];
    if (calls.length) {
      if (++chat.rounds > S.settings.maxRounds && S.settings.maxRounds > 0) { push(chat, { kind: 'note', text: 'Stopped after ' + S.settings.maxRounds + ' tool rounds (Settings → Limits).' }); break; }
      const results = [];
      chat.outImages = [];
      for (const call of calls.slice(0, 8)) {
        if (rt.abort) break;
        const r = await runTool(chat, call);
        results.push('```fusion-result\n' + JSON.stringify({ tool: call.tool, result: r }) + '\n```');
      }
      if (rt.abort) break;
      outImages = (chat.outImages || []).map((i) => i.id).slice(-3);
      payload = results.join('\n');
      if (rt.steer.length) payload += '\n\nUser correction (sent while you worked): ' + rt.steer.splice(0).join('\n');
      if (chat.finished && !rt.steer.length) break;
      continue;
    }
    if (rt.steer.length) { payload = rt.steer.splice(0).join('\n'); push(chat, { kind: 'user', text: payload, started: Date.now(), ended: Date.now() }); continue; }
    if (goalLeft-- > 0 && !chat.finished) { payload = 'Continue toward the goal. Call session_finish when it is fully done.'; push(chat, { kind: 'note', text: 'Goal: continuing (' + goalLeft + ' rounds left)' }); continue; }
    break;
  }
  chat.status = rt.abort ? 'idle' : 'done';
  chat.recovery = null;
  u.ended = Date.now();
  if (chat.finished) push(chat, { kind: 'note', text: 'Finished: ' + chat.finished });
  touch(chat);
  phoneBarDone();
  if (!rt.abort) notifyAll(chat, 'finished', chat.finished || lastAssistant(chat));
  afterTurn(chat, rt.abort ? 'stopped' : 'done');
}
// Bubble replies, spoken replies and live voice.
function afterTurn(chat, state) {
  const reply = cleanReply(lastAssistant(chat)) || chat.finished || '';
  if (state === 'done' && typeof checkinReply === 'function' && checkinReply(chat, reply)) return;
  if (chat.fromBubble) { Native.bubbleReply(reply || 'Done.', state); if (state !== 'done' || !chat.bubbleLive) chat.fromBubble = false; }
  if (state === 'done' && chat.id === S.current && (ui.live || S.settings.speakReplies) && document.visibilityState === 'visible' && reply) {
    Native.speak(reply); // live voice continues on the 'spoke' event
  } else if (ui.live && chat.id === S.current) liveNext();
}
let speakWait = null;
function onOverlaySend(d) {
  let c = current();
  if (!c || c.parent || c.mode === 'zero') { c = newChat(); S.current = c.id; }
  const images = d.shot && d.shot.ok ? [{ id: d.shot.image, thumb: d.shot.thumb }] : [];
  if (d.shot && !d.shot.ok) push(c, { kind: 'note', text: 'Screenshot failed: ' + d.shot.error, error: true });
  if (c.status === 'running' || c.status === 'queued') { rtOf(c).steer.push(d.text); Native.bubbleReply(null, 'Added as a correction to the running task'); return; }
  c.fromBubble = true; c.bubbleLive = !!d.live;
  startTurn(c, d.text + (images.length ? '\n\n(Sent from the floating bubble with a screenshot of what I am looking at.)' : ''), images);
}
function phoneBarDone() { if (!S.chats.some((c) => c.status === 'running')) Native.phoneBarHide(); }
async function pickOn(chat, m, effort, noFast) {
  await page.selectModel(pageOf(chat), { label: m.label, pattern: m.pattern, noFast: !!noFast }, effort || '');
  return pollModel(chat);
}
async function pollModel(chat) {
  for (let i = 0; i < 50; i++) {
    await sleep(400);
    const st = await page.status(pageOf(chat));
    if (st.modelResult && st.modelResult.status !== 'running') return st.modelResult;
  }
  return { status: 'timeout', reason: 'picker did not respond' };
}
async function sendAndWait(chat, text, images) {
  const id = pageOf(chat), rt = rtOf(chat);
  if (images && images.length) {
    const a = await page.attach(id, images);
    if (!a.ok) push(chat, { kind: 'note', text: 'Could not attach the screenshot: ' + a.error, error: true });
    else await sleep(1500);
  }
  if (S.settings.autoInstant && chat.model !== 'instant') {
    const pre = await page.status(id);
    if (pre.ok && pre.limit) {
      push(chat, { kind: 'note', text: 'ChatGPT shows a usage limit — using Instant for this message.' });
      chat.model = 'instant'; chat.effort = ''; chat.limitSwitched = Date.now();
      await pickOn(chat, findModel('instant'), '');
    }
  }
  // The page may still be loading or hydrating (no composer yet), or finishing a reply: keep
  // trying for up to ~40 s, and reload the page once if the composer never shows up.
  let sent = await page.send(id, text), reloaded = false;
  for (let i = 0; !sent.ok && i < 40; i++) {
    if (rt.abort) return { text: '', code: [] };
    if (/sign in/.test(sent.error || '') && i >= 12 && !reloaded) { reloaded = true; page.load(id, chat.url || newChatUrl()); await sleep(4000); }
    await sleep(1000);
    sent = await page.send(id, text);
  }
  if (!sent.ok) throw new Error((sent.error || 'Could not send') + (/sign in/.test(sent.error || '') ? '' : ' — open ⋮ → Diagnose ChatGPT page'));
  chat.slowNote = null;
  let baseline = sent.baseline, sentAt = Date.now(), limitSwitched = false, usersBefore = sent.users | 0, resends = 0;
  let item = null, lastText = '', stable = 0, lastProgress = Date.now(), attempts = 0;
  for (;;) {
    await sleep(1000);
    if (rt.abort) { await page.stop(id); return { text: '', code: [] }; }
    const st = await page.status(id);
    if (!st.ok) { if (st.loading) lastProgress = Date.now(); continue; }
    if (/\/c\//.test(st.url || '') && st.url !== chat.url) chat.url = st.url;
    if (st.limit && !limitSwitched && S.settings.autoInstant && !(item && item.text && item.text.length > 200)) {
      limitSwitched = true;
      push(chat, { kind: 'note', text: 'ChatGPT says you hit a usage limit for this model. Switching to Instant and sending again.' });
      chat.model = 'instant'; chat.effort = ''; chat.limitSwitched = Date.now();
      const r = await pickOn(chat, findModel('instant'), '');
      if (r.status !== 'selected') { push(chat, { kind: 'note', text: 'Could not switch to Instant (' + (r.reason || r.status) + ').', error: true }); }
      else {
        if (item) { chat.items = chat.items.filter((x) => x !== item); item = null; }
        await sleep(600);
        const again = await page.send(id, text);
        if (!again.ok) throw new Error(again.error || 'Could not send again');
        baseline = again.baseline; sentAt = Date.now(); lastText = ''; stable = 0; lastProgress = Date.now();
        touch(chat);
        continue;
      }
    }
    // Did the message really go out? A new user message, a reply or "busy" means yes.
    // 'sent' survives the driver's own 1.8 s check (it flips to retrying/stuck otherwise).
    const confirmed = st.send && st.send.status === 'sent' && st.send.sentAt && Date.now() - st.send.sentAt > 2500;
    const went = item || st.busy || confirmed || (st.userCount | 0) > usersBefore || st.assistantCount > baseline;
    const stuck = st.send && (st.send.status === 'failed' || st.send.status === 'stuck');
    if (!went && (stuck || !st.send || Date.now() - sentAt > 12000)) {
      if (resends >= 3) throw new Error('ChatGPT didn\'t accept the message after 4 tries' + (st.send && st.send.error ? ' (' + st.send.error + ')' : '') + '. Open ⋮ → Diagnose ChatGPT page and send me a screenshot.');
      resends++;
      if (resends === 3) { push(chat, { kind: 'note', text: 'Send didn\'t go through — reloading the ChatGPT page and trying again.' }); page.load(id, st.url || chat.url || newChatUrl()); await sleep(5000); }
      let r = await page.resend(id, text, usersBefore);
      for (let i = 0; !r.ok && i < 15; i++) { await sleep(1000); r = await page.resend(id, text, usersBefore); }
      if (r.ok && r.seq) { sentAt = Date.now(); lastProgress = Date.now(); }
      else if (r.ok && r.skipped) sentAt = Date.now();
      continue;
    }
    if (st.assistantCount > baseline && st.last) {
      if (!item) item = push(chat, { kind: 'assistant', text: '', streaming: true });
      if (st.last.text !== lastText) { lastText = st.last.text; item.text = lastText; stable = 0; lastProgress = Date.now(); touch(chat); }
      else stable++;
      // stable counts 1 s polls with unchanged text: 45 s of no change ends the turn even if a
      // busy signal is stuck on, so a finished reply can't hang the chat.
      if ((!st.busy && (st.lastComplete || stable >= 3)) || stable >= 45) {
        item.streaming = false; item.text = st.last.text; chat.recovery = null; touch(chat);
        return st.last;
      }
    } else if (st.busy) lastProgress = Date.now();
    else if (st.send && st.send.status === 'sent' && !item && Date.now() - sentAt > 45000 && !chat.slowNote) {
      // Thinking models can take minutes before the first reply text: keep waiting (the
      // recovery below re-reads, then reloads, then gives up) instead of failing here.
      chat.slowNote = true; push(chat, { kind: 'note', text: 'ChatGPT is taking a while (thinking models can take minutes) — still waiting. Press Stop to cancel.' });
    }
    if (Date.now() - lastProgress > 75000) {
      chat.recovery = chat.recovery || { since: lastProgress, steps: [] };
      attempts++;
      if (attempts === 1) chat.recovery.steps.push({ t: Date.now(), s: 'Read the ChatGPT page again' });
      else if (attempts === 2) { chat.recovery.steps.push({ t: Date.now(), s: 'Reloaded the ChatGPT page' }); page.load(id, st.url || chat.url || newChatUrl()); }
      // No time limit: keep waiting, re-reading the page every 75 s and reloading it every
      // fourth time. Only Stop ends the wait.
      else if (attempts % 4 === 2) { chat.recovery.steps.push({ t: Date.now(), s: 'Reloaded the ChatGPT page again' }); page.load(id, st.url || chat.url || newChatUrl()); }
      else if (attempts === 3) chat.recovery.steps.push({ t: Date.now(), s: 'Still waiting — press Stop to cancel' });
      lastProgress = Date.now(); touch(chat);
    }
  }
}
function onPageGone(d) {
  const c = S.chats.find((x) => pageOf(x) === d.id);
  if (!c) return;
  c.pageOpen = false;
  if (d.crashed && c.status === 'running') push(c, { kind: 'note', text: 'The ChatGPT page crashed; it is being reopened.' });
  if (c.status === 'running') { page.load(pageOf(c), c.url || newChatUrl()); c.pageOpen = true; }
}
// Close ChatGPT pages of chats that are not working, to keep the phone fast.
function reapPages(idleMs) {
  for (const c of S.chats) {
    if (!c.pageOpen || c.status === 'running' || c.status === 'queued' || c.status === 'waiting') continue;
    if (Date.now() - c.updated < (c.id === S.current ? idleMs * 3 : idleMs)) continue;
    if (!c.url) continue; // temporary chats cannot be reopened; keep them
    page.close(pageOf(c)); c.pageOpen = false;
  }
}
setInterval(() => reapPages(120000), 30000);

// ---- Zero Risk: the app prepares text, the person carries it to and from ChatGPT.
function zeroRiskPrepare(chat, text) {
  push(chat, { kind: 'user', text, started: Date.now(), ended: Date.now() });
  if (chat.title === 'New chat') chat.title = text.split('\n')[0].slice(0, 48);
  let prompt = text;
  if (!chat.primed) { prompt = preamble(chat) + '\n\n---\nTask:\n' + text; chat.primed = true; }
  Native.copy(prompt);
  push(chat, { kind: 'zero', prompt });
  chat.status = 'waiting'; touch(chat);
}
async function zeroRiskReply(chat, text) {
  push(chat, { kind: 'assistant', text });
  const calls = parseTools({ text, code: [] });
  if (!calls.length) { chat.status = 'done'; touch(chat); return; }
  chat.status = 'running';
  const out = [];
  for (const c of calls.slice(0, 8)) out.push('```fusion-result\n' + JSON.stringify({ tool: c.tool, result: await runTool(chat, c) }) + '\n```');
  const prompt = out.join('\n');
  Native.copy(prompt);
  push(chat, { kind: 'zero', prompt, results: true });
  chat.status = 'waiting'; touch(chat);
}

async function compactAndResume(chat) {
  if (chat.status === 'running') return toast('Wait for the chat to finish first');
  toast('Asking ChatGPT for a checkpoint…');
  chat.status = 'running'; touch(chat);
  try {
    await openPage(chat);
    await ensureReady(chat);
    const r = await sendAndWait(chat, 'Write a compact checkpoint for continuing this work in a fresh chat: goal, decisions, files touched, current state, next steps. Plain text, no tool calls.');
    chat.status = 'done';
    const fresh = newChat({ title: chat.title + ' (resumed)', projectId: chat.projectId, mode: chat.mode, model: chat.model, effort: chat.effort });
    fresh.checkpoint = r.text; fresh.plan = chat.plan;
    S.current = fresh.id;
    push(fresh, { kind: 'note', text: 'Resumed from “' + chat.title + '”. The checkpoint goes with your first message.' });
  } catch (e) { failChat(chat, e); }
}

function stopChat(chat) {
  const rt = rtOf(chat);
  rt.abort = true;
  if (Native.phoneInterrupt) Native.phoneInterrupt();
  if (typeof tbRunning !== 'undefined') tbRunning.forEach((x) => x.stop());
  for (const [k, fn] of Object.entries(rt.approvals)) { fn(false); delete rt.approvals[k]; }
  if (chat.mode !== 'zero') page.stop(pageOf(chat));
  const u = lastUser(chat); if (u && !u.ended) u.ended = Date.now();
  chat.status = 'idle'; touch(chat);
  phoneBarDone();
}

// ================================================================ notifications
function notifyAll(chat, what, detail) {
  const p = S.settings.push;
  const title = (p.includeContent ? chat.title : 'A chat') + ' ' + what;
  const body = p.includeContent ? clipText(detail || '', 300) : 'Open Chat Fusion to see it.';
  if (p.local && document.visibilityState !== 'visible') Native.notify(title, body);
  if (p.ntfy && p.ntfyTopic) nativeAsync('ntfy', p.ntfyServer, p.ntfyTopic, title, body);
  if (p.telegram && p.telegramChat) nativeAsync('telegram', 'sendMessage', JSON.stringify({ chat_id: p.telegramChat, text: title + '\n' + body }));
}
// Telegram remote: /status, /stop and /deny only. Nothing can be allowed remotely.
let tgOffset = 0;
async function telegramPoll() {
  const p = S.settings.push;
  if (!p.telegram || !p.telegramChat) return;
  const r = await nativeAsync('telegram', 'getUpdates', JSON.stringify({ offset: tgOffset, timeout: 0 }));
  for (const u of (r.result || [])) {
    tgOffset = u.update_id + 1;
    const m = u.message;
    if (!m || String(m.chat.id) !== String(p.telegramChat)) continue;
    const cmd = (m.text || '').trim().split(/\s+/)[0];
    let reply = 'Commands: /status, /stop, /deny';
    if (cmd === '/status') reply = S.chats.filter((c) => c.status !== 'idle').slice(0, 10).map((c) => (p.includeContent ? c.title : 'chat ' + c.id) + ': ' + c.status).join('\n') || 'Nothing is running.';
    if (cmd === '/stop') { S.chats.filter((c) => c.status === 'running').forEach(stopChat); reply = 'Stopped all running chats.'; }
    if (cmd === '/deny') { let n = 0; for (const c of S.chats) for (const [k, fn] of Object.entries(rtOf(c).approvals)) { fn(false); delete rtOf(c).approvals[k]; n++; } reply = 'Denied ' + n + ' pending request(s).'; }
    nativeAsync('telegram', 'sendMessage', JSON.stringify({ chat_id: p.telegramChat, text: reply }));
  }
}
setInterval(() => telegramPoll().catch(() => {}), 15000);

// ================================================================ DOM helpers
const $ = (s) => document.querySelector(s);
function h(tag, attrs, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (k === 'class') el.className = v; else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (v !== false && v != null) el.setAttribute(k, v === true ? '' : v);
  }
  for (const k of kids.flat()) if (k != null && k !== false) el.append(k instanceof Node ? k : document.createTextNode(String(k)));
  return el;
}
const ic = (name, cls) => h('i', { class: 'ph ph-' + name + (cls ? ' ' + cls : '') });
function fmtTime(t) { return new Date(t).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }); }
function fmtDur(ms) { const s = Math.max(0, Math.round(ms / 1000)); return s < 60 ? s + 's' : Math.floor(s / 60) + 'm ' + (s % 60) + 's'; }
function fmtAgo(t) { const s = (Date.now() - t) / 1000; return s < 60 ? Math.round(s) + 's' : s < 3600 ? Math.round(s / 60) + 'm' : Math.round(s / 3600) + 'h'; }
function richText(text) {
  // Fenced blocks become highlighted code; fusion-tool blocks are hidden (activity rows show
  // them). No HTML from the ChatGPT page is ever inserted: everything is built as text nodes.
  const parts = String(text || '').split(/```([\w+#.-]*)[ \t]*\n?([\s\S]*?)(?:```|$)/g);
  const out = [];
  for (let i = 0; i < parts.length; i += 3) {
    const plain = parts[i].replace(/\n{3,}/g, '\n\n').replace(/^\n+|\n+$/g, '');
    if (plain.trim()) out.push(h('div', {}, inlineCode(plain)));
    if (i + 2 < parts.length && parts[i + 2] != null && !/fusion-(tool|result)/.test(parts[i + 1])) out.push(codeBlock(parts[i + 2].replace(/\n$/, ''), parts[i + 1]));
  }
  return out;
}
// ---- code blocks: language label, copy, horizontal scroll, lightweight highlighting
const KW = {
  js: 'await async break case catch class const continue default delete do else export extends false finally for from function if import in instanceof let new null of return static super switch this throw true try typeof undefined var void while yield',
  py: 'and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield self',
  sh: 'if then else elif fi for in do done case esac while until function return export local echo cd ls mkdir rm cp mv cat grep sed awk sudo pkg apt git npm pip python node chmod chown find touch',
  java: 'abstract boolean break byte case catch char class continue default do double else enum extends final finally float for if implements import instanceof int interface long new null package private protected public return short static super switch this throw throws true false try void while var val fun when object override',
  c: 'auto break case char const continue default do double else enum extern float for goto if int long register return short signed sizeof static struct switch typedef union unsigned void volatile while include define bool true false nullptr class public private template namespace using',
  css: 'important',
  sql: 'select from where insert into values update set delete create table drop alter join left right inner outer on group by order having limit and or not null as distinct',
};
const LANG_ALIAS = { javascript: 'js', jsx: 'js', ts: 'js', typescript: 'js', tsx: 'js', mjs: 'js', json: 'json', python: 'py', py: 'py', bash: 'sh', sh: 'sh', shell: 'sh', zsh: 'sh', console: 'sh', terminal: 'sh',
  java: 'java', kotlin: 'java', kt: 'java', swift: 'java', go: 'c', rust: 'c', rs: 'c', c: 'c', cpp: 'c', 'c++': 'c', cs: 'java', csharp: 'java', css: 'css', scss: 'css', sql: 'sql', html: 'html', xml: 'html', svg: 'html' };
function detectLang(code, label) {
  const l = (label || '').toLowerCase();
  if (LANG_ALIAS[l]) return LANG_ALIAS[l];
  const t = code.trimStart();
  if (/^[{[]/.test(t) && /"\s*:/.test(t)) return 'json';
  if (/^<[a-z!]/i.test(t)) return 'html';
  if (/^(\$ |#!|sudo |pkg |apt |npm |pip |git |cd |ls |mkdir )/m.test(t)) return 'sh';
  if (/^\s*(def |import \w+$|from \w+ import|print\()/m.test(t)) return 'py';
  if (/\b(const|let|function|=>|console\.)\b/.test(t)) return 'js';
  if (/\b(public|private|fun|val|class)\b/.test(t)) return 'java';
  if (/^\s*(select|insert|update|create)\b/im.test(t)) return 'sql';
  return '';
}
function highlight(code, lang) {
  const frag = document.createDocumentFragment();
  if (!lang || code.length > 60000) { frag.append(code); return frag; }
  const kw = new Set((KW[lang] || '').split(' '));
  const com = lang === 'py' || lang === 'sh' ? '#[^\n]*' : lang === 'html' ? '<!--[\\s\\S]*?(?:-->|$)' : lang === 'sql' ? '--[^\n]*' : lang === 'json' ? '(?!)' : '//[^\n]*|/\\*[\\s\\S]*?(?:\\*/|$)';
  const re = new RegExp('(' + com + ')|("(?:\\\\.|[^"\\\\\n])*"?|\'(?:\\\\.|[^\'\\\\\n])*\'?|`(?:\\\\.|[^`\\\\])*`?)|(\\b\\d[\\d_.xXa-fA-F]*\\b)|(</?[A-Za-z][\\w:-]*|\\b[A-Za-z_$][\\w$]*\\b)', 'g');
  let last = 0, m;
  const span = (cls, txt) => { const e = document.createElement('span'); e.className = cls; e.textContent = txt; frag.append(e); };
  while ((m = re.exec(code))) {
    if (m.index > last) frag.append(code.slice(last, m.index));
    if (m[1]) span('tk-c', m[1]);
    else if (m[2]) span(lang === 'json' && /^\s*:/.test(code.slice(re.lastIndex)) ? 'tk-k' : 'tk-s', m[2]);
    else if (m[3]) span('tk-n', m[3]);
    else if (m[4] && (kw.has(m[4]) || (lang === 'html' && m[4][0] === '<'))) span(lang === 'html' ? 'tk-t' : 'tk-w', m[4]);
    else if (m[4] && /^[A-Z]/.test(m[4]) && lang !== 'sh') span('tk-y', m[4]);
    else if (m[4] && code[re.lastIndex] === '(') span('tk-f', m[4]);
    else frag.append(m[0]);
    last = re.lastIndex;
  }
  if (last < code.length) frag.append(code.slice(last));
  return frag;
}
function codeBlock(code, label) {
  const lang = detectLang(code, label);
  const name = (label || '').toLowerCase() || { js: 'javascript', py: 'python', sh: 'shell', json: 'json', html: 'html', java: 'code', c: 'code', css: 'css', sql: 'sql' }[lang] || 'text';
  const pre = h('pre', { class: 'cb-code' + (S.settings.lineNumbers ? ' ln' : '') });
  const body = h('code', {});
  if (S.settings.lineNumbers) code.split('\n').forEach((ln, i, a) => { body.append(h('span', { class: 'cb-ln' }, String(i + 1)), highlight(ln, lang), i < a.length - 1 ? '\n' : ''); });
  else body.append(highlight(code, lang));
  pre.append(body);
  const copy = h('button', { class: 'cb-copy', onclick: () => { Native.copy(code); copy.textContent = 'Copied'; setTimeout(() => { copy.textContent = 'Copy'; }, 1400); } }, 'Copy');
  return h('div', { class: 'cb' + (lang === 'sh' ? ' cb-shell' : '') }, h('div', { class: 'cb-head' }, h('span', { class: 'cb-lang' }, name), copy), pre);
}
function inlineCode(s) {
  const frag = document.createDocumentFragment();
  s.split(/(`[^`\n]+`)/g).forEach((p) => frag.append(p.length > 2 && p[0] === '`' && p[p.length - 1] === '`' ? h('code', {}, p.slice(1, -1)) : document.createTextNode(p)));
  return frag;
}
function allModels() { return MODELS.concat(S.pageModels || []); }
function findModel(id) { return allModels().find((x) => x.id === id); }
function modelOf(c) { return findModel(c ? c.model : S.settings.model) || MODELS[0]; }
function modelLabel(c) { const m = modelOf(c), e = c ? c.effort : S.settings.effort; return m.id === 'current' ? (S.setup.pageModel || 'Default model') : m.short + (e ? ' · ' + e : ''); }
const escRe = (t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
async function loadPageModels(after) {
  toast('Reading the models in your ChatGPT account…');
  let st = await page.status('setup');
  if (!st.ok || !st.composer) { page.load('setup', 'https://chatgpt.com/'); for (let i = 0; i < 25; i++) { await sleep(800); st = await page.status('setup'); if (st.ok && st.composer) break; } }
  await page.call('setup', '__fusion.listModels()');
  let r = null;
  for (let i = 0; i < 12; i++) { await sleep(400); st = await page.status('setup'); if (st.modelList && st.modelList.status !== 'running') { r = st.modelList; break; } }
  if (!r || r.status !== 'done') { toast('Could not read the model list: ' + (r ? r.reason : 'no answer from the page')); return; }
  S.pageModels = r.models.map((m) => ({ id: 'page:' + m.label, label: m.label, short: m.label, group: 'Your ChatGPT account', efforts: [], sub: m.sub, pattern: '^' + escRe(m.label) + '$' }));
  if (r.current) S.setup.pageModel = r.current.split('\n')[0].slice(0, 24);
  save(); scheduleRender();
  toast(r.models.length + ' models found in your account');
  if (after) after();
}
const STATUS_TEXT = { idle: '', running: 'Working', queued: 'Queued', waiting: 'Waiting for you', done: 'Finished', error: 'Failed' };
const mode0 = (c) => (c ? c.mode : S.settings.mode);

// ================================================================ rendering (batched, keyed)
let renderQueued = false, drawerQueued = false;
function scheduleRender() { if (renderQueued) return; renderQueued = true; requestAnimationFrame(() => { renderQueued = false; render(); }); }
function scheduleDrawer() { if (drawerQueued) return; drawerQueued = true; requestAnimationFrame(() => { drawerQueued = false; if (ui.drawerOpen) renderDrawer(); }); }
function render() {
  const c = current();
  if (document.documentElement.dataset.theme !== S.settings.theme) { document.documentElement.dataset.theme = S.settings.theme; if (typeof applyTheme === 'function') applyTheme(true); }
  $('#chatTitle').textContent = c ? c.title : 'New chat';
  const proj = projectById(c ? c.projectId : S.projects[0].id);
  $('#chatSub').textContent = proj.name + (c && STATUS_TEXT[c.status] ? ' · ' + STATUS_TEXT[c.status] : '') + (c && c.parent ? ' · worker' : '') + (ui.live ? ' · Live voice' : '');
  $('#modelLabel').textContent = modelLabel(c);
  const mode = mode0(c);
  $('#modeLabel').textContent = MODES[mode].label;
  $('#btnMode').firstElementChild.className = 'ph ' + MODES[mode].icon;
  $('#btnGoal').classList.toggle('on', !!(c && c.goal));
  const workers = c ? S.chats.filter((w) => w.parent === (c.parent || c.id)) : [];
  const live = workers.filter((w) => w.status === 'running').length;
  $('#agentBadge').textContent = live || workers.length;
  $('#agentBadge').classList.toggle('hidden', !workers.length);
  const toks = c ? c.items.reduce((n, i) => n + (i.text || i.prompt || i.result || '').length, 0) / 4 : 0;
  const pct = Math.min(100, Math.round(toks / CONTEXT_TOKENS * 100));
  $('#ctxText').textContent = pct + '%';
  $('#ctxFill').style.strokeDashoffset = String(47.1 * (1 - pct / 100));
  $('#connDot').classList.toggle('on', !!S.setup.signedIn);
  $('#phoneDot').classList.toggle('on', !!ui.phone.enabled);
  updateSend();
  renderRecovery(c);
  renderTimeline(c);
  renderPlan(c);
  renderComposerImages();
  if (ui.drawerOpen) renderDrawer();
}
function updateSend() {
  const c = current();
  const running = c && (c.status === 'running' || c.status === 'queued');
  const empty = !$('#input').value.trim() && !ui.images.length;
  const btn = $('#btnSend');
  const mic = !running && empty;
  btn.firstElementChild.className = 'ph ' + (running && empty ? 'ph-square' : mic ? (ui.listening ? 'ph-waveform' : 'ph-microphone') : 'ph-arrow-up');
  btn.disabled = false;
  btn.classList.toggle('mic', mic);
  btn.classList.toggle('listening', mic && !!ui.listening);
  $('#input').placeholder = running ? 'Send a correction while it works…' : mode0(c) === 'zero' && c && c.status === 'waiting' ? 'Paste ChatGPT\'s reply here…' : 'Ask anything...';
}
function renderRecovery(c) {
  const row = $('#recovery');
  if (!c || !c.recovery) { row.classList.add('hidden'); return; }
  row.classList.remove('hidden');
  row.classList.toggle('stopped', !!c.recovery.gaveUp);
  row.replaceChildren(h('details', {}, h('summary', {}, ic(c.recovery.gaveUp ? 'warning' : 'clock'),
    (c.recovery.gaveUp ? 'Stuck since ' : 'Waiting for ChatGPT since ') + fmtTime(c.recovery.since) + ' · ' + c.recovery.steps.length + ' step(s)'),
    h('ol', {}, c.recovery.steps.map((s) => h('li', {}, fmtTime(s.t) + ' — ' + s.s)))));
}

const segCache = new Map();
const seenKeys = new Set();
let lastChatRendered = null;
function renderTimeline(c) {
  const tl = $('#tl'), sc = $('#timeline');
  const atBottom = sc.scrollHeight - sc.scrollTop - sc.clientHeight < 120;
  if (!c || !c.items.length) { segCache.clear(); tl.replaceChildren(emptyState()); lastChatRendered = null; return; }
  let fresh = false;
  if (lastChatRendered !== c.id) { segCache.clear(); tl.replaceChildren(); lastChatRendered = c.id; seenKeys.clear(); fresh = true; }
  const segs = segments(c);
  const used = new Set();
  const nodes = segs.map((sg) => {
    let hit = segCache.get(sg.key);
    if (!hit || hit.sig !== sg.sig) {
      hit = { sig: sg.sig, el: sg.build() };
      segCache.set(sg.key, hit);
      // Animate a row only the first time it appears (streaming rebuilds must not replay it).
      if (!seenKeys.has(sg.key)) { seenKeys.add(sg.key); if (!fresh) hit.el.classList.add('enter'); }
    }
    used.add(sg.key);
    return hit.el;
  });
  for (const k of [...segCache.keys()]) if (!used.has(k)) segCache.delete(k);
  // Touch the DOM only from the first node that changed.
  let i = 0;
  for (; i < nodes.length; i++) if (tl.children[i] !== nodes[i]) break;
  if (i < nodes.length || tl.children.length !== nodes.length) {
    while (tl.children.length > i) tl.removeChild(tl.lastChild);
    for (let j = i; j < nodes.length; j++) tl.appendChild(nodes[j]);
  }
  if (fresh) sc.scrollTop = sc.scrollHeight;
  else if (atBottom || c.status === 'running') sc.scrollTo({ top: sc.scrollHeight, behavior: 'smooth' });
}
function segments(c) {
  const rt = rtOf(c), out = [], items = c.items;
  const lastU = lastUser(c);
  const running = c.status === 'running' || c.status === 'queued';
  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    if (it.kind === 'tool' && !it.approval) {
      const group = [it];
      while (i + 1 < items.length && items[i + 1].kind === 'tool' && !items[i + 1].approval) group.push(items[++i]);
      const key = 'g' + group[0].id;
      const open = ui.openGroups.has(key);
      const sig = JSON.stringify(group.map((g) => [g.id, g.state, g.status, g.meta, ui.openItems.has(g.id)])) + open;
      out.push({ key, sig, build: () => buildGroup(c, group, key, open) });
      continue;
    }
    const resolver = !!rt.approvals[it.id];
    const sig = JSON.stringify([it.text && it.text.length, it.streaming, it.state, it.status, it.approval, resolver, it.result && it.result.length,
      it.kind === 'worker' ? (chatById(it.workerId) || {}).status : 0, it.kind === 'zero' ? c.status : 0]);
    out.push({ key: it.id, sig, build: () => buildItem(c, it) });
    if (it.kind === 'user') {
      const live = it === lastU && running;
      if (it.ended || live) out.push({ key: 'w' + it.id, sig: String(it.ended) + live, build: () => workedRow(it, live) });
    }
  }
  const last = items[items.length - 1];
  if (running && last && !(last.kind === 'assistant' && last.streaming) && !Object.keys(rt.approvals).length)
    out.push({ key: 'thinking', sig: c.status, build: () => h('div', { class: 'turn-now' }, c.status === 'queued' ? 'Queued' : 'Thinking') });
  return out;
}
function workedRow(u, live) {
  const el = h('div', { class: 'turn-worked' });
  if (live) { el.dataset.live = String(u.started); el.append(h('span', {}, 'Working for '), h('b', {}, fmtDur(Date.now() - u.started))); }
  else el.append(h('span', {}, 'Worked for '), h('b', {}, fmtDur(u.ended - u.started)));
  return el;
}
setInterval(() => { for (const el of document.querySelectorAll('.turn-worked[data-live]')) el.lastChild.textContent = fmtDur(Date.now() - +el.dataset.live); }, 1000);

function emptyState() {
  const mode = mode0(current());
  const tips = mode === 'browser' ? [['chat-text', 'Explain how Android scoped storage works'], ['pencil-simple', 'Draft a release note for my app']]
    : [['device-mobile', 'Open Settings and turn on dark mode'], ['terminal-window', 'Write a script that lists my biggest files, then run it'], ['list-checks', 'Read README.md and make a plan'], ['robot', 'Split this into two workers: tests and docs']];
  return h('div', { class: 'empty-state' },
    !S.setup.signedIn ? h('div', { class: 'signin-card' }, h('b', {}, 'Sign in to ChatGPT first'),
      h('p', {}, 'Chat Fusion uses your own ChatGPT account. You only sign in once.'),
      h('div', {}, h('button', { class: 'btn-pill primary', onclick: signInSheet }, ic('sign-in'), 'Sign in'))) : null,
    h('h1', {}, 'What should we work on?'),
    h('p', {}, MODES[mode].desc),
    h('div', { class: 'suggest' }, tips.map(([i, t]) => h('button', { onclick: () => { $('#input').value = t; autosize(); $('#input').focus(); } }, ic(i), t))));
}
const TOOL_ICON = { read: 'eye', list: 'folder-simple', find: 'magnifying-glass', write: 'pencil-simple', edit: 'pencil-simple', exec: 'lightning',
  agents: 'robot', session_finish: 'check-circle', phone_observe: 'device-mobile', phone_list_apps: 'device-mobile', phone_tap: 'hand-pointing',
  phone_long_press: 'hand-pointing', phone_swipe: 'arrows-vertical', phone_type: 'keyboard', phone_key: 'device-mobile', phone_open_app: 'app-window', phone_wait: 'clock' };
function toolTitle(it) {
  const a = it.args || {};
  switch (it.tool) {
    case 'read': return 'Read ' + (a.path || '');
    case 'list': return 'Listed ' + (a.path || 'project');
    case 'find': return 'Searched ' + (a.text ? '"' + a.text + '"' : a.name || '');
    case 'write': return (it.state === 'ok' ? 'Wrote ' : 'Write ') + (a.path || '');
    case 'edit': return (it.state === 'ok' ? 'Edited ' : 'Edit ') + (a.path || '');
    case 'exec': return (it.state === 'run' ? 'Running ' : 'Ran ') + (a.command || '');
    case 'agents': return a.action === 'spawn' ? 'Started worker ' + (a.name || '') : 'Workers: ' + (a.action || '');
    case 'session_finish': return 'Finished';
    default: return it.tool.startsWith('phone_') ? describePhone(a) : it.tool;
  }
}
function toolTag(it) {
  if (it.tool === 'write' || it.tool === 'edit') return h('span', { class: 'tag' }, 'diff');
  if (it.tool === 'exec') return h('span', { class: 'tag shell' }, 'shell');
  if (it.tool.startsWith('phone_')) return h('span', { class: 'tag phone' }, 'phone');
  return null;
}
function toolStats(it) {
  const s = h('span', { class: 'act-stats' });
  if (it.state === 'err') { s.append(h('span', { class: 'bad' }, '✗')); return s; }
  if (it.state !== 'ok') return null;
  if (it.add != null) s.append(h('span', { class: 'add' }, '+' + it.add), ' ', h('span', { class: 'del' }, '−' + it.del));
  else if (it.tool === 'exec') s.append(it.exit === 0 ? '✓ ' : h('span', { class: 'bad' }, 'exit ' + it.exit + ' '), (it.ms / 1000).toFixed(1) + 's');
  else return null;
  return s;
}
function buildGroup(c, group, key, open) {
  const last = group[group.length - 1];
  const wrap = h('div', { class: 'act-group' + (open ? ' open' : '') });
  if (group.length > 1) {
    wrap.append(h('button', { class: 'act-row act-head', onclick: () => { ui.openGroups.has(key) ? ui.openGroups.delete(key) : ui.openGroups.add(key); scheduleRender(); } },
      ic(TOOL_ICON[last.tool] || 'activity'), h('span', { class: 'act-title' }, toolTitle(last)), h('span', { class: 'act-count' }, group.length), ic('caret-down', 'act-chev')));
    wrap.append(h('div', { class: 'act-items' }, group.map((it) => buildActItem(it))));
  } else { wrap.className = 'act-group open'; wrap.append(buildActItem(last)); }
  return wrap;
}
function buildActItem(it) {
  const open = ui.openItems.has(it.id);
  return h('div', { class: 'act-item' + (it.state === 'run' ? ' running' : '') + (open ? ' open' : '') },
    h('button', { class: 'act-row', style: 'width:100%;text-align:left', onclick: () => { open ? ui.openItems.delete(it.id) : ui.openItems.add(it.id); scheduleRender(); } },
      ic(TOOL_ICON[it.tool] || 'activity'), toolTag(it), h('span', { class: 'act-title' }, toolTitle(it)), it.meta ? h('span', { class: 'act-meta' }, it.meta) : null, toolStats(it)),
    h('div', { class: 'detail' }, it.shot ? h('img', { class: 'act-shot', src: it.shot, alt: 'Screenshot sent to ChatGPT' }) : null,
      it.state === 'err' ? h('div', { class: 'note err', style: 'text-align:left' }, it.status) : null, h('pre', { class: 'tool-call' }, JSON.stringify(it.args)), it.result ? h('pre', {}, it.result) : null));
}
function buildItem(c, it) {
  switch (it.kind) {
    case 'user': return h('div', { class: 'msg user' }, it.images && it.images.length ? h('div', { class: 'msg-images' }, it.images.map((i) => i.thumb ? h('img', { src: i.thumb, alt: i.name || 'Screenshot' }) : h('div', { class: 'composer-file' }, ic('file'), h('span', {}, i.name || 'file')))) : null, it.text.replace(/\n\n\(Sent from the floating bubble[^)]*\)$/, ''));
    case 'assistant': return h('div', { class: 'msg assistant' }, richText(stripToolText(it.text)));
    case 'note': return h('div', { class: 'note' + (it.error ? ' err' : '') }, it.text);
    case 'worker': return buildAgentRow(chatById(it.workerId), it.task, () => openChat(it.workerId));
    case 'zero': return buildZero(c, it);
    case 'step': return buildStep(c, it);
    case 'tool': return buildApproval(c, it);
  }
  return h('div');
}
function buildApproval(c, it) {
  const resolver = rtOf(c).approvals[it.id];
  const phone = it.tool.startsWith('phone_');
  const title = it.tool === 'exec' ? 'Run this command?' : phone ? 'Use your phone?' : 'Allow this change?';
  const card = h('div', { class: 'ureq approval', 'data-open': resolver ? '' : null },
    h('div', { class: 'ureq-head' }, ic(phone ? 'device-mobile' : it.tool === 'exec' ? 'terminal-window' : 'pencil-simple'), h('b', {}, title), h('span', { class: 'ureq-state' }, resolver ? 'Waiting for you' : it.status)),
    h('div', { class: 'cmd-box' }, h('div', { class: 'cmd-box-head' }, h('span', {}, it.tool === 'exec' ? 'Command' : phone ? 'Action' : 'File')), h('pre', {}, it.approval || '')));
  if (it.tool === 'exec') card.append(h('div', { class: 'kv' }, 'Folder', h('code', {}, inProject(c, it.args.cwd))));
  if (it.tool === 'write') card.append(h('details', {}, h('summary', { class: 'fine' }, lines(it.args.content) + ' lines'), h('div', { class: 'cmd-box' }, h('pre', {}, clipText(it.args.content, 3000)))));
  if (resolver) card.append(h('div', { class: 'ureq-actions' },
    h('button', { class: 'btn-pill primary', onclick: () => resolver(true) }, 'Allow'),
    h('button', { class: 'btn-pill', onclick: () => { const r = rtOf(c); if (it.tool === 'exec') r.allowExec = true; else if (phone) { if (/observe|list_apps|wait/.test(it.tool)) r.allowSee = true; else r.allowAct = true; } else r.allowWrite = true; resolver(true); } }, 'Allow for this chat'),
    h('button', { class: 'btn-quiet danger', onclick: () => resolver(false) }, 'Deny')));
  return card;
}
function buildStep(c, it) {
  const resolver = rtOf(c).approvals[it.id];
  const a = it.args || {};
  const card = h('div', { class: 'ureq', 'data-open': resolver ? '' : null },
    h('div', { class: 'ureq-head' }, ic('terminal-window'), h('b', {}, 'Step for you'), h('span', { class: 'ureq-state' }, resolver ? 'Waiting for you' : it.state === 'err' ? 'Skipped' : 'Done')),
    a.purpose ? h('p', {}, a.purpose) : null,
    h('div', { class: 'cmd-box' }, h('div', { class: 'cmd-box-head' }, h('span', {}, 'Command'), h('button', { class: 'fine', onclick: () => { Native.copy(a.command || ''); toast('Copied'); } }, 'Copy')), h('pre', {}, a.command || '')),
    h('div', { class: 'kv' }, 'Folder', h('code', {}, inProject(c, a.cwd))),
    a.expect ? h('div', { class: 'kv' }, 'Expect', h('span', {}, a.expect)) : null,
    h('p', { class: 'fine' }, 'Run it yourself, for example in Termux: Chat Fusion does not run or check it.'));
  if (resolver) {
    const note = h('input', { placeholder: 'What did you see? (optional)' });
    card.append(h('div', { class: 'ureq-actions' }, note, h('button', { class: 'btn-pill', onclick: () => resolver(note.value || true) }, 'Mark as done'),
      h('button', { class: 'btn-quiet', onclick: () => resolver(false) }, 'Skip')));
  }
  return card;
}
function buildAgentRow(w, task, onclick, n) {
  if (!w) return h('div', { class: 'note' }, 'Worker removed');
  const running = w.status === 'running';
  const acts = w.items.filter((i) => i.kind === 'tool' || i.kind === 'step').length;
  const idx = n || (S.chats.filter((x) => x.parent === w.parent).reverse().indexOf(w) + 1);
  return h('button', { class: 'agent-row', style: 'text-align:left;width:100%', onclick },
    h('span', { class: 'agent-av' }, String(idx), h('span', { class: 'presence' + (running ? ' on' : '') })),
    h('span', { class: 'agent-body' }, h('span', { class: 'agent-name' }, h('span', {}, w.workerName || w.title), h('time', {}, fmtAgo(w.created))),
      h('span', { class: 'agent-task' }, task || ''),
      h('span', { class: 'agent-meta' }, h('span', { class: running ? 'working' : 'state' }, running ? 'Working' : STATUS_TEXT[w.status] || 'Idle'), ' · ' + acts + ' actions')));
}
function buildZero(c, it) {
  const active = c.status === 'waiting' && it === c.items.filter((i) => i.kind === 'zero').pop();
  return h('div', { class: 'ureq zr-card', 'data-open': active ? '' : null },
    h('div', { class: 'ureq-head' }, ic('shield-check'), h('b', {}, it.results ? 'Tool results copied' : 'Prompt copied'), h('span', { class: 'ureq-state' }, active ? 'Your turn' : 'Sent')),
    h('p', { class: 'fine' }, 'Paste it into ChatGPT yourself and send it. Zero Risk never reads or operates the ChatGPT page.'),
    h('details', {}, h('summary', { class: 'fine' }, 'Show text · ' + it.prompt.length + ' characters'), h('div', { class: 'cmd-box' }, h('pre', {}, clipText(it.prompt, 3000)))),
    active ? h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill', onclick: () => { Native.copy(it.prompt); toast('Copied again'); } }, ic('copy'), 'Copy'),
      h('button', { class: 'btn-pill', onclick: () => page.show('zero-manual', 'ChatGPT (you send)') }, 'Open ChatGPT'),
      h('button', { class: 'btn-pill primary', onclick: () => { const t = Native.paste(); if (!t.trim()) return toast('Clipboard is empty'); zeroRiskReply(c, t); } }, 'Paste reply')) : null);
}
function renderPlan(c) {
  const dock = $('#planDock');
  if (!c || !c.plan || !c.plan.length) { dock.classList.add('hidden'); return; }
  dock.classList.remove('hidden');
  dock.classList.toggle('collapsed', ui.planCollapsed);
  const doneN = c.plan.filter((s) => s.status === 'completed').length;
  dock.replaceChildren(
    h('button', { class: 'plan-head', onclick: () => { ui.planCollapsed = !ui.planCollapsed; renderPlan(c); } }, ic('list-checks'), h('b', {}, 'Plan'), h('span', { class: 'count' }, doneN + ' / ' + c.plan.length), ic('caret-up')),
    h('ol', { class: 'plan-list' }, c.plan.map((s, i) => h('li', { class: s.status }, h('span', { class: 'plan-mark' }, s.status === 'completed' ? '✓' : String(i + 1)), s.text))));
}
function renderComposerImages() {
  const box = $('#composerImages');
  box.classList.toggle('hidden', !ui.images.length);
  box.replaceChildren(...ui.images.map((im, i) => h('div', { class: 'composer-image' }, im.file ? h('div', { class: 'composer-file' }, ic('file'), h('span', {}, im.name)) : h('img', { src: im.thumb, alt: im.name || 'Screenshot' }),
    h('button', { 'aria-label': 'Remove', onclick: () => { ui.images.splice(i, 1); renderComposerImages(); updateSend(); } }, ic('x')))));
}
function groupLabel(t) {
  const d = new Date(t), now = new Date(), day = 864e5;
  const diff = Math.floor((new Date(now.toDateString()) - new Date(d.toDateString())) / day);
  return diff <= 0 ? 'Today' : diff === 1 ? 'Yesterday' : diff < 7 ? 'Previous 7 days' : diff < 30 ? 'Previous 30 days' : 'Older';
}
function renderDrawer() {
  const q = ui.search.toLowerCase();
  $('#projectList').replaceChildren(...S.projects.map((p) => h('button', { class: 'side-chat' + (ui.project === p.id ? ' active' : ''), onclick: () => { ui.project = ui.project === p.id ? null : p.id; renderDrawer(); } },
    ic('folder-simple'), h('span', { class: 'name' }, p.name), h('span', { class: 'mode' }, S.chats.filter((c) => c.projectId === p.id && !c.parent).length || ''),
    h('span', { onclick: (e) => { e.stopPropagation(); projectSheet(p); } }, ic('dots-three')))));
  const list = $('#chatList');
  list.replaceChildren();
  const chats = S.chats.filter((c) => !c.parent && (!ui.project || c.projectId === ui.project) && (!q || c.title.toLowerCase().includes(q)))
    .sort((a, b) => (b.pinned - a.pinned) || (b.updated - a.updated));
  let last = '';
  for (const c of chats) {
    const g = c.pinned ? 'Pinned' : groupLabel(c.updated);
    if (g !== last) { list.append(h('div', { class: 'side-group' }, g)); last = g; }
    const st = { running: 'run', queued: 'wait', waiting: 'wait', error: 'err' }[c.status] || '';
    list.append(h('button', { class: 'side-chat' + (c.id === S.current ? ' active' : ''), onclick: () => openChat(c.id) },
      st ? h('span', { class: 'st ' + st }) : null, h('span', { class: 'name' }, c.title),
      h('span', { class: 'mode' }, c.mode === 'zero' ? 'ZR' : c.mode === 'browser' ? 'chat' : ''),
      h('span', { onclick: (e) => { e.stopPropagation(); chatMenu(c); } }, ic('dots-three'))));
  }
  if (!chats.length) list.append(h('div', { class: 'side-empty' }, ui.project ? 'No chats in this project yet.' : 'No chats yet.'));
}
function openChat(id) { S.current = id; save(); toggleDrawer(false); ui.images = []; render(); }
function toggleDrawer(open) {
  ui.drawerOpen = open;
  if (open) renderDrawer();
  $('#drawer').classList.toggle('open', open);
  $('#scrim').classList.toggle('show', open || ui.sheetOpen);
}
function openSheet(title, body, full) {
  closePopover();
  $('#sheetTitle').textContent = title;
  $('#sheetBody').replaceChildren(...[].concat(body).filter((x) => x != null && x !== false));
  $('#sheetBody').scrollTop = 0;
  $('#sheet').classList.toggle('full', !!full);
  ui.sheetOpen = true;
  $('#sheet').classList.add('open'); $('#scrim').classList.add('show');
}
function closeSheet() { ui.sheetOpen = false; $('#sheet').classList.remove('open'); $('#scrim').classList.toggle('show', ui.drawerOpen); }
function openPopover(children, anchor) {
  const p = $('#popover');
  p.replaceChildren(...children.filter(Boolean));
  p.classList.remove('hidden');
  if (ui.popAnchor && ui.popAnchor !== anchor) ui.popAnchor.classList.remove('open');
  ui.popAnchor = anchor || null;
  if (anchor) anchor.classList.add('open');
}
function closePopover() { $('#popover').classList.add('hidden'); if (ui.popAnchor) ui.popAnchor.classList.remove('open'); ui.popAnchor = null; }
let toastTimer;
function toast(t, action) {
  const el = $('#toast');
  el.replaceChildren(t, action ? h('button', { onclick: () => { action.fn(); el.classList.add('hidden'); } }, action.label) : '');
  el.classList.remove('hidden'); clearTimeout(toastTimer); toastTimer = setTimeout(() => el.classList.add('hidden'), action ? 4500 : 2600);
}
const sw = (label, sub, get, set) => {
  const b = h('button', { class: 'switch', role: 'switch', 'aria-checked': String(!!get()) });
  b.addEventListener('click', () => { const v = !get(); set(v); b.setAttribute('aria-checked', String(v)); save(); scheduleRender(); });
  return h('div', { class: 'setting' }, h('span', { class: 't' }, label, sub ? h('small', {}, sub) : null), b);
};
const seg = (label, sub, val, opts, set, rerender) => h('div', { class: 'setting' }, h('span', { class: 't' }, label, sub ? h('small', {}, sub) : null),
  h('span', { class: 'seg' }, opts.map(([k, l]) => h('button', { class: val === k ? 'sel' : '', onclick: () => { set(k); save(); rerender(); } }, l))));

// ================================================================ model & effort popover (Chat On Steroids style)
function modelPopover(showList) {
  const c = current();
  const holder = c && !c.started ? c : null;
  const target = holder || S.settings;
  const m = findModel(target.model) || MODELS[0];
  const set = (k, v) => { target[k] = v; S.settings[k] = v; save(); scheduleRender(); };
  if (showList || !m.efforts.length) {
    const groups = {};
    for (const x of (S.pageModels || [])) (groups[x.group] = groups[x.group] || []).push(x);
    for (const x of MODELS) if (!(S.pageModels || []).length || x.group === 'Default') (groups[x.group] = groups[x.group] || []).push(x);
    const kids = [];
    kids.push(h('button', { class: 'menu-item', onclick: (e) => { e.stopPropagation(); closePopover(); loadPageModels(() => modelPopover(true)); } }, ic('arrows-clockwise'),
      h('span', { class: 't' }, (S.pageModels || []).length ? 'Refresh models from ChatGPT' : 'Load the models in my ChatGPT account', h('small', {}, 'Reads ChatGPT\'s own model picker'))));
    if (c && c.started) kids.push(h('div', { class: 'menu-label' }, 'This chat keeps ' + modelLabel(c) + '. Changes apply to new chats.'));
    for (const [g, ms] of Object.entries(groups)) {
      kids.push(h('div', { class: 'menu-label' }, g));
      for (const x of ms) kids.push(h('button', { class: 'menu-item' + (x.id === target.model ? ' sel' : ''), onclick: (e) => {
        e.stopPropagation();
        set('model', x.id);
        if (!x.efforts.includes(target.effort)) set('effort', x.efforts[Math.min(2, x.efforts.length - 1)] || '');
        x.efforts.length ? modelPopover(false) : closePopover();
      } }, h('span', { class: 't' }, x.id === 'current' ? 'Keep ChatGPT\'s current model' : x.id.startsWith('page:') ? x.label : x.label + ' (Web)', h('small', {}, x.efforts.length ? x.efforts.join(' · ') : x.id === 'current' ? (S.setup.pageModel ? 'Now: ' + S.setup.pageModel : 'Leave ChatGPT\'s picker as it is') : x.sub || (x.group === 'Pro' ? 'Pro reasoning' : ''))), x.id === target.model ? ic('check') : null));
    }
    kids.push(h('div', { class: 'menu-label' }, 'Selected in ChatGPT\'s own picker before the first message. Your plan\'s limits apply.'));
    return openPopover(kids, $('#btnModel'));
  }
  const idx = Math.max(0, m.efforts.indexOf(target.effort));
  const n = m.efforts.length;
  const pos = (i) => (n === 1 ? 100 : (i / (n - 1)) * 100);
  const track = h('div', { style: 'position:absolute;left:23px;right:23px;top:0;bottom:0' },
    ...m.efforts.map((e, i) => (i <= idx ? null : h('span', { class: 'effort-tick', style: 'left:' + pos(i) + '%' }))),
    h('div', { class: 'effort-knob', style: 'left:calc(' + pos(idx) + '% + 20px)' }));
  const slider = h('div', { class: 'effort-slider' }, h('div', { class: 'effort-fill', style: 'width:calc(' + pos(idx) + '% * (100% - 46px) / 100% + 46px)' }), track);
  slider.querySelector('.effort-fill').style.width = 'calc((100% - 46px) * ' + (pos(idx) / 100) + ' + 46px)';
  slider.addEventListener('pointerdown', (e) => {
    e.stopPropagation();
    const r = track.getBoundingClientRect();
    const f = (e.clientX - r.left) / r.width * 100;
    let best = 0; m.efforts.forEach((x, i) => { if (Math.abs(pos(i) - f) < Math.abs(pos(best) - f)) best = i; });
    if (m.efforts[best] !== target.effort) { set('effort', m.efforts[best]); modelPopover(false); }
  });
  openPopover([
    h('div', { class: 'effort-head' }, ic('lightning'), h('div', { class: 'effort-title' }, target.effort || m.efforts[0]), h('button', { onclick: (e) => { e.stopPropagation(); set('effort', m.efforts[Math.min(2, n - 1)]); modelPopover(false); } }, ic('arrow-clockwise'))),
    h('button', { class: 'effort-model', onclick: (e) => { e.stopPropagation(); modelPopover(true); } }, m.label, ic('caret-right')),
    slider, h('div', { class: 'effort-ends' }, h('span', {}, m.efforts[0]), h('span', {}, m.efforts[n - 1])),
  ], $('#btnModel'));
}
function modePopover() {
  const c = current();
  const cur = mode0(c);
  openPopover(Object.entries(MODES).map(([k, m]) => h('button', { class: 'menu-item' + (cur === k ? ' sel' : ''), onclick: () => {
    S.settings.mode = k; if (c && !c.primed && !c.items.length) c.mode = k; save(); closePopover(); scheduleRender();
    if (c && c.primed && c.mode !== k) toast('This chat stays ' + MODES[c.mode].label + '. New chats use ' + m.label + '.');
  } }, ic(m.icon.replace('ph-', '')), h('span', { class: 't' }, m.label, h('small', {}, m.desc)), cur === k ? ic('check') : null)), $('#btnMode'));
}
function plusPopover() {
  openPopover([
    h('button', { class: 'menu-item', onclick: () => { closePopover(); attachFiles(); } }, ic('paperclip'), h('span', { class: 't' }, 'Attach files', h('small', {}, 'Photos, PDFs, documents, code — sent to ChatGPT with your next message'))),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); setLive(!ui.live); } }, ic('microphone'), h('span', { class: 't' }, ui.live ? 'End live voice' : 'Live voice', h('small', {}, 'Talk hands-free: it listens, ChatGPT answers out loud, repeat'))),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); toggleBubble(!S.settings.bubble); } }, ic('cursor-click'), h('span', { class: 't' }, S.settings.bubble ? 'Hide the floating bubble' : 'Share screen (floating bubble)', h('small', {}, 'A bubble over every app: ask about what you see, ChatGPT gets a screenshot and can tap for you'))),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); captureOtherApp(); } }, ic('camera'), h('span', { class: 't' }, 'Screenshot another app', h('small', {}, 'Switch to it; Chat Fusion captures it after 4 seconds and comes back'))),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); phoneSheet(); } }, ic('device-mobile'), h('span', { class: 't' }, 'Phone control', h('small', {}, ui.phone.enabled ? 'On — ChatGPT can see and use your screen' : 'Off — turn on to let ChatGPT use your phone'))),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); filesSheet(); } }, ic('folder-simple'), h('span', { class: 't' }, 'Project files')),
    h('button', { class: 'menu-item', onclick: () => { closePopover(); const c = current(); if (c && c.url) { c.pageOpen = true; page.load(pageOf(c), c.url); } page.show(c && c.pageOpen ? pageOf(c) : 'setup', c ? c.title : 'ChatGPT'); } }, ic('globe-hemisphere-west'), h('span', { class: 't' }, 'Open the ChatGPT page', h('small', {}, 'Attach files there, or check the live conversation'))),
  ], $('#btnPlus'));
}
async function attachFiles() {
  const r = await nativeAsync('pickFiles');
  if (!r.ok) return toast(r.error || 'Could not open files');
  let n = 0;
  for (const f of r.files || []) {
    if (!f.ok) { toast(f.name + ': ' + f.error); continue; }
    ui.images.push({ id: f.id, thumb: f.thumb || '', name: f.name, file: !f.thumb }); n++;
  }
  renderComposerImages(); updateSend();
  if (n) toast(n + (n === 1 ? ' file' : ' files') + ' attached');
}
function toggleBubble(on) {
  refreshPhone();
  if (on && !ui.phone.enabled) { phoneSheet(); return toast('Turn on phone control first'); }
  S.settings.bubble = on; save();
  Native.bubble(on);
  toast(on ? 'Bubble on — switch to any app and tap it' : 'Bubble hidden');
}
async function captureOtherApp() {
  refreshPhone();
  if (!ui.phone.enabled) { phoneSheet(); return toast('Turn on phone control first'); }
  toast('Switch to the app you want. Capturing in 4 seconds…');
  await sleep(600);
  Native.appToBack();
  await sleep(4000);
  const r = await nativeAsync('phoneScreenshot');
  Native.appToFront();
  if (!r.ok) return toast(r.error || 'Screenshot failed');
  ui.images.push({ id: r.image, thumb: r.thumb });
  renderComposerImages(); updateSend();
  toast('Screenshot added. It is sent with your next message.');
}

// ================================================================ sheets
function chatMenu(c) {
  const projects = S.projects.filter((p) => p.id !== c.projectId);
  const item = (icon, label, sub, fn, danger) => h('button', { class: 'menu-item', style: danger ? 'color:var(--red)' : '', onclick: fn }, ic(icon), h('span', { class: 't' }, label, sub ? h('small', {}, sub) : null));
  openSheet(c.title, [
    item('push-pin-simple', c.pinned ? 'Unpin' : 'Pin to top', null, () => { c.pinned = !c.pinned; touch(c); closeSheet(); }),
    item('pencil-simple', 'Rename', null, () => renameSheet(c)),
    c.mode !== 'zero' ? item('globe-hemisphere-west', 'Open its ChatGPT page', 'See or fix the live conversation', () => { closeSheet(); if (!c.pageOpen && c.url) page.load(pageOf(c), c.url); c.pageOpen = true; page.show(pageOf(c), c.title); }) : null,
    c.mode !== 'zero' ? item('magnifying-glass', 'Diagnose ChatGPT page', 'What the app sees on the page', () => diagnose(c)) : null,
    c.mode !== 'zero' ? item('arrows-clockwise', 'Compact & Resume', 'Carry a checkpoint into a fresh chat', () => { closeSheet(); compactAndResume(c); }) : null,
    projects.length ? h('div', { class: 'menu-label' }, 'Move to project') : null,
    ...projects.map((p) => item('folder-simple', p.name, null, () => {
      const from = c.projectId; c.projectId = p.id; touch(c); closeSheet();
      toast('Moved to ' + p.name, { label: 'Undo', fn: () => { c.projectId = from; touch(c); } });
    })),
    h('div', { class: 'menu-sep' }),
    item('trash', 'Delete chat', null, () => {
      stopChat(c); page.close(pageOf(c));
      for (const w of S.chats.filter((x) => x.parent === c.id)) { stopChat(w); page.close(pageOf(w)); }
      S.chats = S.chats.filter((x) => x !== c && x.parent !== c.id);
      if (S.current === c.id) S.current = null; save(); render(); closeSheet();
    }, true),
  ]);
}
async function diagnose(c) {
  const id = c.pageOpen ? pageOf(c) : 'setup';
  if (!c.pageOpen && c.url) { page.load(pageOf(c), c.url); c.pageOpen = true; }
  openSheet('Diagnose', [h('p', { class: 'lead' }, 'Reading the ChatGPT page…')]);
  await sleep(c.pageOpen ? 300 : 3000);
  const r = await page.call(c.pageOpen ? pageOf(c) : id, '__fusion.debug()');
  const text = JSON.stringify(Object.assign({ session: hasSession(), app: 'v3.7' }, r), null, 1);
  openSheet('Diagnose', [h('p', { class: 'lead' }, 'This shows what the app finds on the ChatGPT page. No messages or account details are included.'),
    h('div', { class: 'cmd-box' }, h('pre', {}, text)),
    h('div', { class: 'ureq-actions', style: 'margin-top:12px' }, h('button', { class: 'btn-pill', onclick: () => { Native.copy(text); toast('Copied'); } }, ic('copy'), 'Copy'),
      h('button', { class: 'btn-pill', onclick: () => { closeSheet(); page.show(c.pageOpen ? pageOf(c) : 'setup', c.title); } }, 'Open the page'))]);
}
function renameSheet(c) {
  const inp = h('input', { value: c.title });
  openSheet('Rename chat', [h('label', { class: 'field' }, 'Name', inp), h('button', { class: 'btn-pill primary', onclick: () => { c.title = inp.value.trim() || c.title; touch(c); closeSheet(); } }, 'Save')]);
}
function projectSheet(p) {
  const name = h('input', { value: p ? p.name : '', placeholder: 'My app' });
  const rel = h('textarea', { rows: 3, placeholder: 'projects/shared-lib' }, p ? (p.related || []).join('\n') : '');
  openSheet(p ? p.name : 'New project', [
    h('label', { class: 'field' }, 'Name', name),
    p ? h('p', { class: 'path' }, p.folder) : h('p', { class: 'lead' }, 'A folder is made in the app workspace. ChatGPT works only inside it.'),
    h('label', { class: 'field' }, 'Related folders', rel, h('small', {}, 'Context only. They never become the working folder and never widen access.')),
    h('button', { class: 'btn-pill primary', onclick: () => {
      const n = name.value.trim(); if (!n) return toast('Name it first');
      const related = rel.value.split('\n').map((s) => s.trim()).filter(Boolean);
      if (p) { p.name = n; p.related = related; }
      else { const slug = n.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || uid(); const np = { id: uid(), name: n, folder: 'projects/' + slug, related }; Native.mkdir(np.folder); S.projects.push(np); }
      save(); render(); closeSheet();
    } }, 'Save'),
  ]);
}
function agentsSheet() {
  const c = current();
  const parent = c && c.parent ? chatById(c.parent) : c;
  const ws = parent ? S.chats.filter((w) => w.parent === parent.id).reverse() : [];
  const active = ws.filter((w) => w.status === 'running' || w.status === 'queued');
  const hist = ws.filter((w) => !active.includes(w));
  const task = (w) => (w.items.find((i) => i.kind === 'user') || {}).text || '';
  openSheet('Sub-agents', [
    h('p', { class: 'lead' }, 'ChatGPT can split independent jobs across workers. Each keeps its own ChatGPT chat and context.'),
    h('div', { class: 'group-title' }, 'Active · ' + active.length + ' / ' + ws.length),
    ...(active.length ? active.map((w) => buildAgentRow(w, clipText(task(w), 80), () => { closeSheet(); openChat(w.id); }, ws.indexOf(w) + 1)) : [h('p', { class: 'fine lead' }, 'None working right now.')]),
    hist.length ? h('div', { class: 'group-title' }, 'History · ' + hist.length) : null,
    ...hist.map((w) => buildAgentRow(w, clipText(task(w), 80), () => { closeSheet(); openChat(w.id); }, ws.indexOf(w) + 1)),
    c && c.parent ? h('button', { class: 'btn-pill', style: 'margin-top:14px', onclick: () => { closeSheet(); openChat(c.parent); } }, ic('arrow-left'), 'Back to the main chat') : null,
  ]);
}
function filesSheet(dir) {
  const c = current();
  const proj = projectById(c ? c.projectId : S.projects[0].id);
  dir = dir || proj.folder;
  Native.mkdir(proj.folder);
  const r = J(Native.list(dir));
  const rows = (r.entries || []).sort((a, b) => (b.dir - a.dir) || a.name.localeCompare(b.name)).map((e) => h('button', { class: 'file-row', onclick: () => {
    const path = dir + '/' + e.name;
    if (e.dir) return filesSheet(path);
    const f = J(Native.read(path, 0, 0));
    openSheet(e.name, [h('p', { class: 'path' }, path + ' · ' + e.size + ' bytes'), h('div', { class: 'cmd-box', style: 'margin-top:10px' }, h('pre', {}, f.ok ? f.text : f.error)),
      h('div', { class: 'ureq-actions', style: 'margin-top:12px' }, h('button', { class: 'btn-pill', onclick: () => filesSheet(dir) }, ic('arrow-left'), 'Back'), h('button', { class: 'btn-pill', onclick: () => { Native.copy(f.text || ''); toast('Copied'); } }, ic('copy'), 'Copy'))]);
  } }, ic(e.dir ? 'folder-simple' : 'file-text'), h('span', { class: 'n' }, e.name), h('span', { class: 's' }, e.dir ? '' : e.size + ' B')));
  const term = h('input', { placeholder: 'ls -la' });
  openSheet('Files', [
    h('div', { class: 'ureq-actions' }, h('span', { class: 'path', style: 'flex:1' }, dir), dir !== proj.folder ? h('button', { class: 'btn-quiet', onclick: () => filesSheet(dir.split('/').slice(0, -1).join('/')) }, ic('arrow-up'), ' Up') : null),
    ...(rows.length ? rows : [h('p', { class: 'lead', style: 'margin-top:14px' }, 'Empty folder')]),
    h('div', { class: 'group-title' }, 'Terminal · you run it'),
    h('div', { class: 'term' }, term, h('button', { class: 'btn-pill primary', onclick: async () => {
      const cb = 'cb' + (++seq); openDock(cb, term.value); closeSheet();
      const res = await new Promise((resolve) => { pending.set(cb, resolve); Native.exec(dir, term.value, 120, cb); });
      dockDone(cb, res);
    } }, 'Run')),
  ]);
}

// ---- sign-in
function signInSheet() {
  const status = h('div', { class: 'status-line' }, h('span', { class: 'dot' + (S.setup.signedIn ? ' on' : '') }), S.setup.signedIn ? 'Signed in to ChatGPT' : 'Not signed in');
  const cookie = h('textarea', { rows: 4, placeholder: '__Secure-next-auth.session-token=…; oai-did=…; …' });
  const steps = h('ol', { class: 'lead', style: 'padding-left:18px;font-size:13px;margin-top:6px' },
    h('li', {}, 'On your computer, open chatgpt.com signed in.'),
    h('li', {}, 'Press F12 → Network, reload, and click the first chatgpt.com request.'),
    h('li', {}, 'Under Request Headers, copy the whole value of "cookie".'),
    h('li', {}, 'Send it to your phone privately and paste it here.'));
  openSheet('Sign in to ChatGPT', [
    status,
    h('div', { class: 'group-title' }, 'Recommended'),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, ic('sign-in')), h('div', {},
      h('h3', {}, 'Sign in with your ChatGPT account'),
      h('p', {}, 'Opens ChatGPT\'s login inside the app and comes back here as soon as you are in. "Continue with email" works best: ChatGPT emails you a code or asks for your password.'),
      h('p', { class: 'warn', style: 'margin-top:6px' }, 'Google sign-in and passkeys don\'t work inside apps on Android. If that\'s how you sign in, use the option below.'),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', onclick: startSignIn }, 'Sign in')))),
    h('div', { class: 'group-title' }, 'Signed up with Google or a passkey?'),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, ic('monitor')), h('div', {},
      h('h3', {}, 'Use my computer\'s session'),
      h('p', {}, 'Copy your signed-in ChatGPT session from a computer.'), steps,
      h('label', { class: 'field' }, 'Cookie', cookie, h('small', {}, 'This is your login. It stays in this app\'s private browser storage. Never share it with anyone.')),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill', onclick: async () => {
        const v = cookie.value.trim(); if (!v) return toast('Paste the cookie value first');
        const r = J(Native.importCookies(v));
        if (!r.ok) return toast(r.error || 'Import failed');
        toast('Imported ' + r.count + ' cookies. Checking…');
        page.load('setup', 'https://chatgpt.com/');
        await sleep(3000);
        checkSignIn(true);
      } }, 'Import and check')))),
    S.setup.signedIn ? h('button', { class: 'btn-quiet danger', style: 'margin-top:14px', onclick: () => {
      Native.signOut(); S.setup.signedIn = false; S.setup.smoke = false;
      for (const c of S.chats) { if (c.pageOpen) page.close(pageOf(c)); c.pageOpen = false; }
      page.close('setup'); save(); render(); signInSheet(); toast('Signed out');
    } }, ic('sign-out'), ' Sign out') : null,
  ], true);
}
const hasSession = () => !!(Native.hasSession && Native.hasSession());
function onSignedIn() {
  ui.signWatch = false;
  if (S.setup.signedIn && ui.signedToast) return;
  ui.signedToast = true;
  S.setup.signedIn = true; save();
  closeSheet();
  toast('Signed in to ChatGPT ✓');
  runSmoke(true);
  scheduleRender();
}
async function startSignIn() {
  closeSheet();
  ui.signedToast = false;
  // Already signed in (the login cookie exists): open ChatGPT itself, not the login page.
  page.load('setup', hasSession() ? 'https://chatgpt.com/' : 'https://chatgpt.com/auth/login');
  page.show('setup', 'Sign in to ChatGPT — comes back by itself');
  if (Native.signInWatch) Native.signInWatch();
  ui.signWatch = true;
  for (let i = 0; i < 300 && ui.signWatch; i++) {
    await sleep(2000);
    const st = await page.status('setup');
    if ((st.ok && st.signedIn) || hasSession()) { Native.pageHide(); onSignedIn(); return; }
  }
}
async function checkSignIn(report) {
  if (hasSession()) { S.setup.signedIn = true; save(); scheduleRender(); if (report) { toast('Signed in to ChatGPT ✓'); if (ui.sheetOpen) signInSheet(); } return true; }
  for (let i = 0; i < 6; i++) {
    const st = await page.status('setup');
    if (st.ok) {
      S.setup.signedIn = !!st.signedIn; save(); scheduleRender();
      if (report) { toast(st.signedIn ? 'Signed in to ChatGPT ✓' : 'Not signed in yet'); if (ui.sheetOpen) signInSheet(); }
      return st.signedIn;
    }
    await sleep(1500);
  }
  return false;
}
async function runSmoke(quiet) {
  const r = await page.smoke('setup');
  S.setup.smoke = !!(r.signedIn && r.composer);
  S.setup.smokeText = r.ok ? ['Signed in: ' + (r.signedIn ? 'yes' : 'no'), 'composer: ' + (r.composer ? 'found' : 'missing'), 'model picker: ' + (r.modelPicker ? 'found' : 'missing')].join(' · ') : 'Failed: ' + r.error;
  if (r.ok) S.setup.signedIn = !!r.signedIn;
  save(); scheduleRender();
  if (r.ok && r.modelPicker && !(S.pageModels || []).length) loadPageModels();
  if (!quiet && ui.sheetOpen) setupSheet();
}
function setupSheet() {
  const st = S.setup;
  refreshPhone();
  const step = (n, done, title, sub, ...actions) => h('div', { class: 'step' + (done ? ' done' : '') }, h('span', { class: 'step-mark' }, done ? '✓' : String(n)),
    h('div', {}, h('h3', {}, title), h('p', {}, sub), actions.length ? h('div', { class: 'row' }, actions) : null));
  openSheet('Setup', [h('div', { class: 'steps' },
    step(1, st.signedIn, 'Sign in to ChatGPT', 'Your session stays on this phone.', h('button', { class: 'btn-pill primary', onclick: signInSheet }, st.signedIn ? 'Account' : 'Sign in')),
    step(2, st.smoke, 'Check the connection', st.smokeText || 'Checks that the ChatGPT composer and model picker are reachable.', h('button', { class: 'btn-pill', onclick: () => { st.smokeText = 'Checking…'; setupSheet(); runSmoke(); } }, 'Run check')),
    step(3, ui.phone.enabled, 'Phone control (optional)', 'Lets ChatGPT see your screen, take screenshots, tap, type and open apps.', h('button', { class: 'btn-pill', onclick: phoneSheet }, 'Set up')),
    step(4, st.access, 'Choose access', 'Writes, commands and phone actions ask first by default.', h('button', { class: 'btn-pill', onclick: () => { st.access = true; save(); settingsSheet(); } }, 'Review')),
    step(5, st.push, 'Notifications (optional)', 'Android, ntfy or your own Telegram bot.', h('button', { class: 'btn-pill', onclick: () => { st.push = true; save(); notifySheet(); } }, 'Set up'))),
  h('p', { class: 'fine lead', style: 'margin-top:14px' }, 'Independent app. Not affiliated with OpenAI. Your plan\'s limits and OpenAI\'s terms apply; supervise automation.')]);
}

// ---- phone control
function phoneSheet() {
  refreshPhone();
  const p = S.settings.perm;
  const on = ui.phone.enabled;
  const preview = h('div');
  openSheet('Phone control', [
    h('div', { class: 'status-line' }, h('span', { class: 'dot' + (on ? ' on' : '') }), on ? 'On — Chat Fusion can see and use the screen' : 'Off'),
    h('p', { class: 'lead', style: 'margin-top:12px' }, 'With phone control, ChatGPT can read what is on your screen, take screenshots and see them, tap, swipe, type and open apps — like Chat On Steroids\' desktop control, on your phone. A bar at the top shows when it acts, with a Stop button.'),
    !on ? h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '1'), h('div', {}, h('h3', {}, 'Turn it on in Android'),
      h('p', {}, 'Settings → Accessibility → Installed apps (or Downloaded apps) → Chat Fusion phone control → On. If it is greyed out on Android 13+: App info → ⋮ → Allow restricted settings, then try again.'),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', onclick: () => Native.openAccessibilitySettings() }, 'Open Accessibility settings')))) : null,
    h('div', { class: 'group-title' }, 'Permissions'),
    seg('See the screen', 'Read the screen and take screenshots', p.phoneSee, [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.phoneSee = v; }, phoneSheet),
    seg('Act on the phone', 'Tap, swipe, type, keys and open apps', p.phoneAct, [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.phoneAct = v; }, phoneSheet),
    on ? sw('Floating bubble (share screen)', 'Chat over any app; each message can include a screenshot. A ring shows every tap ChatGPT makes.', () => !!S.settings.bubble, (v) => toggleBubble(v)) : null,
    sw('Read replies aloud', 'Uses Android text-to-speech', () => !!S.settings.speakReplies, (v) => { S.settings.speakReplies = v; }),
    h('p', { class: 'fine lead', style: 'margin-top:8px' }, 'It never types passwords, payment details or one-time codes: those come to you as a step. Apps that block screenshots (banking, protected video) stay black.'),
    on ? h('div', { class: 'group-title' }, 'Try it') : null,
    on ? h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill', onclick: async () => { const r = await nativeAsync('phoneScreenshot'); preview.replaceChildren(r.ok ? h('img', { src: r.thumb, style: 'width:140px;border-radius:12px;margin-top:10px', alt: 'Test screenshot' }) : h('p', { class: 'warn' }, r.error)); } }, ic('camera'), 'Test screenshot'),
      h('button', { class: 'btn-pill', onclick: async () => { const r = await nativeAsync('phoneObserve', 60); preview.replaceChildren(h('div', { class: 'cmd-box', style: 'margin-top:10px' }, h('pre', {}, r.ok ? clipText(compactTree(r.nodes), 2500) : r.error))); } }, ic('eye'), 'Read screen')) : null,
    preview,
  ]);
}

function settingsSheet() {
  const p = S.settings.perm;
  const num = (label, val, set, min, max) => h('label', { class: 'field' }, label, h('input', { type: 'number', min, max, value: val, onchange: (e) => { set(Math.max(min, Math.min(max, e.target.value | 0))); save(); } }));
  openSheet('Settings', [
    h('button', { class: 'menu-item', onclick: signInSheet }, ic('user-circle'), h('span', { class: 't' }, 'ChatGPT account', h('small', {}, S.setup.signedIn ? 'Signed in' : 'Not signed in')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: permissionsSheet }, ic('shield-check'), h('span', { class: 't' }, 'Permissions', h('small', {}, 'Everything the app can use, in one place')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: phoneSheet }, ic('device-mobile'), h('span', { class: 't' }, 'Phone control', h('small', {}, ui.phone.enabled ? 'On' : 'Off')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: toolManager }, ic('wrench'), h('span', { class: 't' }, 'Tool Manager', h('small', {}, tbAll().length + ' custom tools · ' + tbLive().length + ' on')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: phoneFilesSheet }, ic('folder-open'), h('span', { class: 't' }, 'Phone files', h('small', {}, sdOn() ? 'All files access on' : 'Off')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: shizukuSheet }, ic('terminal'), h('span', { class: 't' }, 'Shizuku', h('small', {}, (() => { const z = shizukuState(); return z.granted ? 'Connected as ' + z.as : z.running ? 'Needs permission' : z.installed ? 'Not running' : 'Not installed'; })())), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: persistentSheet }, ic('infinity'), h('span', { class: 't' }, 'Persistent mode', h('small', {}, S.settings.persistent ? 'On' + (S.settings.checkinMin ? ' · check-ins every ' + S.settings.checkinMin + ' min' : '') : 'Off')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: mcpSheet }, ic('plugs-connected'), h('span', { class: 't' }, 'MCP server', h('small', {}, J(Native.mcpStatus()).running ? 'Running' + (S.settings.mcp.publicUrl ? ' · public' : ' · Wi-Fi') : 'Off')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: notifySheet }, ic('bell'), h('span', { class: 't' }, 'Phone notifications', h('small', {}, 'Android, ntfy, Telegram')), ic('caret-right')),
    h('button', { class: 'menu-item', onclick: setupSheet }, ic('list-checks'), h('span', { class: 't' }, 'Setup'), ic('caret-right')),
    h('div', { class: 'group-title' }, 'Access'),
    sw('Read files', 'Read and search the project folder', () => p.read, (v) => { p.read = v; }),
    sw('Read-only mode', 'Blocks every write and command', () => p.readOnly, (v) => { p.readOnly = v; }),
    seg('File changes', null, p.write, [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.write = v; }, settingsSheet),
    seg('Commands', null, p.exec, [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.exec = v; }, settingsSheet),
    sw('Workers', 'Let ChatGPT split work across parallel chats', () => p.workers, (v) => { p.workers = v; }),
    sw('Session finish', 'ChatGPT says when a task is done', () => p.finish, (v) => { p.finish = v; }),
    h('div', { class: 'group-title' }, 'Limits'),
    num('Chats at once', S.settings.chatsAtOnce, (v) => { S.settings.chatsAtOnce = v; }, 1, 3),
    num('Tool rounds per message (0 = no limit)', S.settings.maxRounds, (v) => { S.settings.maxRounds = v; }, 0, 1000),
    num('Goal rounds', S.settings.goalRounds, (v) => { S.settings.goalRounds = v; }, 1, 50),
    h('div', { class: 'group-title' }, 'ChatGPT'),
    sw('Use Instant when a limit is hit', 'When ChatGPT says you\'ve used up a model, or it isn\'t available, switch to Instant and resend', () => S.settings.autoInstant, (v) => { S.settings.autoInstant = v; }),
    sw('Temporary chats', 'Not saved in ChatGPT history. A temporary chat cannot be reopened after its page closes.', () => S.settings.temporaryChats, (v) => { S.settings.temporaryChats = v; }),
    h('div', { class: 'group-title' }, 'Appearance'),
    seg('Theme', null, S.settings.theme, [['dark', 'Dark'], ['light', 'Light']], (v) => { S.settings.theme = v; render(); }, settingsSheet),
    ...appearanceRows(settingsSheet),
    sw('Let ChatGPT restyle the app', 'theme_set: colours, text, bubbles and particles', () => !!p.theme, (v) => { p.theme = v; }),
    S.settings.customTheme ? h('button', { class: 'btn-pill', onclick: () => { themeTool({ tool: 'theme_reset' }); settingsSheet(); toast('Theme reset'); } }, ic('arrow-counter-clockwise'), 'Reset theme “' + S.settings.customTheme.name + '”') : null,
    h('div', { class: 'group-title' }, 'About'),
    h('p', { class: 'lead' }, 'Chat Fusion merges Chat On Steroids and Codex ChatGPT Web (both MIT) into one Android app. Independent and unofficial; not affiliated with or endorsed by OpenAI. ChatGPT and Codex are OpenAI trademarks.'),
  ]);
}
function notifySheet() {
  const p = S.settings.push;
  const topic = h('input', { value: p.ntfyTopic, placeholder: 'a-long-random-topic-name' });
  const server = h('input', { value: p.ntfyServer });
  const token = h('input', { type: 'password', placeholder: Native.hasTelegramToken() ? 'Saved — paste to replace' : '123456:ABC…' });
  const info = h('p', { class: 'fine lead' }, p.telegramChat ? 'Linked to your bot.' : 'Not linked.');
  const swp = (label, sub, key) => sw(label, sub, () => p[key], (v) => { p[key] = v; });
  openSheet('Phone notifications', [
    h('p', { class: 'lead' }, 'Get a message when a chat finishes, needs you or fails.'),
    swp('Android notifications', 'While the app is in the background', 'local'),
    swp('Include chat names and answers', 'Off: messages only say that something happened', 'includeContent'),
    h('div', { class: 'group-title' }, 'ntfy'),
    swp('Send to ntfy', 'Free app. Anyone who knows the topic can read it.', 'ntfy'),
    h('label', { class: 'field' }, 'Topic', topic), h('label', { class: 'field' }, 'Server', server),
    h('button', { class: 'btn-pill', onclick: async () => { p.ntfyTopic = topic.value.trim(); p.ntfyServer = server.value.trim(); save(); const r = await nativeAsync('ntfy', p.ntfyServer, p.ntfyTopic, 'Chat Fusion', 'Test notification'); toast(r.ok ? 'Sent' : r.error); } }, 'Save & test'),
    h('div', { class: 'group-title' }, 'Telegram · your own bot'),
    swp('Send to Telegram', 'Also answers /status, /stop and /deny. Nothing can be allowed remotely.', 'telegram'),
    h('label', { class: 'field' }, 'Bot token from @BotFather', token), info,
    h('button', { class: 'btn-pill', onclick: () => linkTelegram(token.value.trim(), info) }, 'Link bot'),
  ]);
}
async function linkTelegram(token, info) {
  if (token) Native.setTelegramToken(token);
  if (!Native.hasTelegramToken()) return toast('Paste the bot token first');
  const me = await nativeAsync('telegram', 'getMe', '{}');
  if (!me.ok) return toast('Telegram: ' + (me.description || me.error || 'token rejected'));
  const code = Math.random().toString(36).slice(2, 8).toUpperCase();
  info.textContent = 'Send this to @' + me.result.username + ' in Telegram:  /start ' + code + '  (waiting up to 2 minutes)';
  for (let i = 0; i < 40; i++) {
    await sleep(3000);
    const r = await nativeAsync('telegram', 'getUpdates', JSON.stringify({ offset: tgOffset }));
    for (const u of (r.result || [])) {
      tgOffset = u.update_id + 1;
      if (u.message && (u.message.text || '').trim() === '/start ' + code) {
        S.settings.push.telegramChat = String(u.message.chat.id); S.settings.push.telegram = true; save();
        info.textContent = 'Linked to @' + me.result.username + '.';
        nativeAsync('telegram', 'sendMessage', JSON.stringify({ chat_id: u.message.chat.id, text: 'Chat Fusion is linked. Try /status.' }));
        return;
      }
    }
  }
  info.textContent = 'No code received. Try again.';
}

// ================================================================ command dock
let dockId = null;
function openDock(id, cmd) { dockId = id; $('#dock').classList.remove('hidden'); $('#dockTitle').textContent = '$ ' + cmd; $('#dockOut').textContent = ''; }
function dockAppend(id, chunk) { if (id !== dockId) return; const o = $('#dockOut'); o.textContent = clipText(o.textContent + chunk, 20000); o.scrollTop = o.scrollHeight; }
function dockDone(id, res) {
  if (id !== dockId) return;
  const o = $('#dockOut');
  if (!o.textContent && res.output) o.textContent = res.output;
  o.textContent += '\n[' + (res.ok === false ? 'error: ' + res.error : 'exit ' + res.exitCode + (res.timedOut ? ', timed out' : '') + ' · ' + res.ms + ' ms') + ']';
  o.scrollTop = o.scrollHeight;
}

// ================================================================ composer
// Live transcript card: new words fade in one by one; earlier words never re-render.
let vcWords = [];
function voiceCard(text) {
  let card = $('#voiceCard');
  if (!card) {
    card = h('div', { id: 'voiceCard', class: 'voice-card' }, h('div', { class: 'vc-label' }, h('span', { class: 'vc-bars' }, h('i'), h('i'), h('i'), h('i')), h('span', { class: 'vc-state' }, 'Listening')), h('div', { class: 'vc-text' }));
    $('#app').append(card);
  }
  if (text == null) { card.classList.remove('show'); vcWords = []; return; }
  const box = card.querySelector('.vc-text');
  const words = text.split(/\s+/).filter(Boolean);
  let same = 0;
  while (same < vcWords.length && same < words.length && vcWords[same] === words[same]) same++;
  while (box.childNodes.length > same) box.removeChild(box.lastChild);
  for (let i = same; i < words.length; i++) box.append(h('span', { class: 'vc-word' }, (i ? ' ' : '') + words[i]));
  vcWords = words;
  card.querySelector('.vc-state').textContent = ui.live ? 'Live voice · listening' : 'Listening';
  requestAnimationFrame(() => card.classList.add('show'));
}
async function voiceInput() {
  if (ui.listening) { Native.stopListening(); ui.listening = false; updateSend(); voiceCard(null); return; }
  ui.listening = true; updateSend();
  voiceCard('');
  const r = await nativeAsync('listen');
  ui.listening = false; updateSend();
  setTimeout(() => voiceCard(null), r.ok && r.text ? 500 : 0);
  if (!r.ok) { if (ui.live && r.code !== 7 && r.code !== 6) toast(r.error); if (ui.live) liveNext(); return; }
  if (!r.text) { if (ui.live) liveNext(); return; }
  $('#input').value = r.text; autosize();
  onSend();
}
// Live voice: listen → send → ChatGPT answers (spoken) → listen again.
function liveNext() {
  if (!ui.live) return;
  const c = current();
  if (c && (c.status === 'running' || c.status === 'queued')) { clearTimeout(speakWait); speakWait = setTimeout(liveNext, 1200); return; }
  clearTimeout(speakWait); speakWait = setTimeout(voiceInput, 400);
}
function setLive(on) {
  ui.live = on;
  if (on) { toast('Live voice on — speak; it answers out loud and listens again'); liveNext(); }
  else { Native.stopListening(); Native.stopSpeaking(); ui.listening = false; toast('Live voice off'); }
  scheduleRender();
}
function onSend() {
  const inp = $('#input');
  const text = inp.value.trim();
  let c = current();
  if (!text && !ui.images.length && !(c && (c.status === 'running' || c.status === 'queued'))) { voiceInput(); return; }
  if (!text && !ui.images.length) { if (c && (c.status === 'running' || c.status === 'queued')) stopChat(c); return; }
  if (!S.setup.signedIn && mode0(c) !== 'zero') { signInSheet(); return toast('Sign in to ChatGPT first'); }
  if (!c) { c = newChat(); S.current = c.id; }
  const images = ui.images.splice(0);
  inp.value = ''; autosize(); renderComposerImages();
  if (c.mode === 'zero' && c.status === 'waiting') return zeroRiskReply(c, text);
  if (c.status === 'running' || c.status === 'queued') {
    rtOf(c).steer.push(text);
    push(c, { kind: 'note', text: 'Correction queued — it goes with the next message to ChatGPT.' });
    return;
  }
  const body = text || (images.some((i) => i.file || /^file-/.test(i.id)) ? 'Here are the files I attached.' : 'Here is a screenshot of my screen.');
  const full = c.checkpoint ? 'Checkpoint from the previous chat:\n' + c.checkpoint + '\n\n' + body : body;
  c.checkpoint = null;
  startTurn(c, full, images);
  scheduleRender();
}
function autosize() { const t = $('#input'); t.style.height = 'auto'; t.style.height = Math.min(150, t.scrollHeight) + 'px'; updateSend(); }

$('#btnSend').addEventListener('click', onSend);
$('#input').addEventListener('input', autosize);
$('#btnMenu').addEventListener('click', () => toggleDrawer(true));
$('#scrim').addEventListener('click', () => { closeSheet(); toggleDrawer(false); });
$('#sheetClose').addEventListener('click', closeSheet);
$('#btnModel').addEventListener('click', (e) => { e.stopPropagation(); if (ui.popAnchor === $('#btnModel')) closePopover(); else modelPopover(false); });
$('#btnMode').addEventListener('click', (e) => { e.stopPropagation(); if (ui.popAnchor === $('#btnMode')) closePopover(); else modePopover(); });
$('#btnPlus').addEventListener('click', (e) => { e.stopPropagation(); if (ui.popAnchor === $('#btnPlus')) closePopover(); else plusPopover(); });
$('#btnGoal').addEventListener('click', () => { const c = current(); if (!c) return toast('Start a chat first'); c.goal = !c.goal; touch(c); toast(c.goal ? 'Goal on: keeps going until the task is finished' : 'Goal off'); });
$('#btnAgents').addEventListener('click', agentsSheet);
$('#btnFiles').addEventListener('click', () => { toggleDrawer(false); filesSheet(); });
$('#btnPhone').addEventListener('click', () => { toggleDrawer(false); phoneSheet(); });
$('#btnMore').addEventListener('click', () => { const c = current(); if (c) chatMenu(c); else toast('Start a chat first'); });
$('#btnNewChat').addEventListener('click', () => { const c = newChat({ projectId: ui.project || undefined }); openChat(c.id); });
$('#btnNewProject').addEventListener('click', () => projectSheet());
$('#btnSettings').addEventListener('click', () => { toggleDrawer(false); settingsSheet(); });
$('#btnAccount').addEventListener('click', () => { toggleDrawer(false); signInSheet(); });
$('#btnChatGPT').addEventListener('click', () => { toggleDrawer(false); page.show('setup', 'ChatGPT'); });
$('#btnSearch').addEventListener('click', () => { $('#chatSearch').classList.toggle('hidden'); $('#chatSearch').focus(); });
$('#chatSearch').addEventListener('input', (e) => { ui.search = e.target.value; renderDrawer(); });
$('#dockClose').addEventListener('click', () => $('#dock').classList.add('hidden'));
$('#dockStop').addEventListener('click', () => { if (dockId) Native.stopExec(dockId); });
document.addEventListener('click', (e) => { const p = $('#popover'); if (!p.classList.contains('hidden') && !p.contains(e.target)) closePopover(); });

// Chats that were working when the app closed cannot resume their wait; mark them.
for (const c of S.chats) {
  c.pageOpen = false;
  if (c.status === 'running' || c.status === 'queued') {
    c.status = 'idle';
    const u = lastUser(c); if (u && !u.ended) u.ended = Date.now();
    c.items.push({ id: uid(), kind: 'note', t: Date.now(), text: 'The app closed while this chat was working. Open its ChatGPT page to see the reply.' });
  }
}
refreshPhone();
if (S.settings.bubble && ui.phone.enabled) Native.bubble(true);
if (hasSession()) S.setup.signedIn = true;
render();
const crash = Native.lastCrash ? Native.lastCrash() : '';
if (crash) openSheet('Chat Fusion closed unexpectedly', [h('p', { class: 'lead' }, 'This is what Android reported last time. Copy it and send it to whoever maintains this build.'),
  h('div', { class: 'err-box' }, clipText(crash, 4000)), h('div', { class: 'ureq-actions', style: 'margin-top:12px' }, h('button', { class: 'btn-pill', onclick: () => { Native.copy(crash); toast('Copied'); } }, ic('copy'), 'Copy report'))]);
else if (!S.setup.signedIn && !S.chats.length) setTimeout(signInSheet, 300);
window.FusionApp = { S, ui, runTool, permissionsSheet: () => permissionsSheet(), shizukuSheet: () => shizukuSheet(), onTunnelUrl: (d) => onTunnelUrl(d), toolManager: () => toolManager(), mcpSheet: () => mcpSheet(), persistentSheet: () => persistentSheet(), phoneFilesSheet: () => phoneFilesSheet(), toolDetail: (n) => toolDetail(n), render, openChat, newChat, push, touch, modelPopover, modePopover, plusPopover, settingsSheet, setupSheet, agentsSheet, filesSheet, notifySheet, phoneSheet, signInSheet, chatMenu, startTurn, rtOf };

// ---- Material 3 touch feedback: a ripple from the touch point, and a tinted top bar on scroll.
(function m3Touch() {
  const SEL = '.tb-btn, .btn-pill, .btn-quiet, .menu-item, .side-item, .side-chat, .cz, .model-chip, .send, .seg button, .suggest button';
  document.addEventListener('pointerdown', (e) => {
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const el = e.target.closest && e.target.closest(SEL);
    if (!el || el.disabled) return;
    const r = el.getBoundingClientRect(), d = Math.hypot(r.width, r.height) * 2;
    const s = document.createElement('span');
    s.className = 'm3-ripple';
    s.style.cssText = 'width:' + d + 'px;height:' + d + 'px;left:' + (e.clientX - r.left - d / 2) + 'px;top:' + (e.clientY - r.top - d / 2) + 'px';
    el.appendChild(s);
    setTimeout(() => s.remove(), 600);
  }, { passive: true });
  const tl = document.querySelector('.timeline'), bar = document.querySelector('.app-topbar');
  if (tl && bar) tl.addEventListener('scroll', () => bar.classList.toggle('scrolled', tl.scrollTop > 4), { passive: true });
})();
