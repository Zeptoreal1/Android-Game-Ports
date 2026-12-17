/* Chat Fusion — one mobile app merging Chat On Steroids (workspace, tools, workers, plans,
 * steps for you, phone notifications, projects) and Codex ChatGPT Web (web model catalog,
 * Browser-only / Full harness / Zero Risk modes, temporary chats, five-tab cap, smoke test).
 * Both upstream projects are MIT licensed; see ../../../../../NOTICE.md. */
'use strict';
// Older Android System WebView builds (before Chrome 86) lack replaceChildren.
if (!Element.prototype.replaceChildren) {
  Element.prototype.replaceChildren = function (...nodes) { while (this.firstChild) this.removeChild(this.firstChild); this.append(...nodes); };
}

// ---------------------------------------------------------------- native bridge
const Native = window.FusionNative;
const pending = new Map();
let seq = 0;
function nativeAsync(method, ...args) {
  return new Promise((resolve) => {
    const cb = 'cb' + (++seq);
    pending.set(cb, resolve);
    Native[method](...args, cb);
  });
}
function J(s) { try { return JSON.parse(s); } catch (e) { return { ok: false, error: 'bad json' }; } }
const pageEvents = [];
window.Fusion = {
  reply(cb, json) { const r = pending.get(cb); if (r) { pending.delete(cb); r(J(json)); } },
  event(type, json) {
    const data = J(json);
    if (type === 'execOutput') dockAppend(data.id, data.chunk);
    if (type === 'pageHidden') render();
    pageEvents.push({ type, data });
  },
  back() {
    if (ui.sheetOpen) { closeSheet(); return true; }
    if (ui.drawerOpen) { toggleDrawer(false); return true; }
    return false;
  },
};
const page = {
  call(id, expr) { return nativeAsync('pageCall', id, expr); },
  status(id) { return page.call(id, '__fusion.status()'); },
  send(id, text) { return page.call(id, '__fusion.send(' + JSON.stringify(text) + ')'); },
  stop(id) { return page.call(id, '__fusion.stop()'); },
  smoke(id) { return page.call(id, '__fusion.smoke()'); },
  selectModel(id, m, e) { return page.call(id, '__fusion.selectModel(' + JSON.stringify(m) + ',' + JSON.stringify(e || '') + ')'); },
  load(id, url) { Native.pageLoad(id, url); },
  show(id, title) { Native.pageShow(id, title || 'ChatGPT'); },
  close(id) { Native.pageClose(id); },
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------------------------------------------------------------- catalog
// Web models as Codex ChatGPT Web lists them; availability depends on the account.
const MODELS = [
  { id: 'current', label: "ChatGPT's current model", group: 'Default', efforts: [], pattern: '' },
  { id: 'luna', label: 'GPT-5.6 Luna', group: 'Free / Go', efforts: ['Default', 'Think'], pattern: '^(GPT[-\\s]?5\\.6\\s+)?Luna$' },
  { id: 'sol62', label: 'GPT-6.2 Sol', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^((GPT[-\\s]?)?6\\.2(\\s+Sol)?|Latest)$' },
  { id: 'sol6', label: 'GPT-6 Sol', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^(GPT[-\\s]?)?6(\\s+Sol)?$' },
  { id: 'sol56', label: 'GPT-5.6 Sol', group: 'Paid plans', efforts: ['Instant', 'Medium', 'High', 'Extra High'], pattern: '^GPT[-\\s]?5\\.6(\\s+Sol)?$' },
  { id: 'pro6', label: 'GPT-6 Pro', group: 'Pro (when your account has it)', efforts: [], pattern: '^(GPT[-\\s]?)?6(\\s+Astra)?\\s+Pro$' },
  { id: 'pro56', label: 'GPT-5.6 Pro', group: 'Pro (when your account has it)', efforts: [], pattern: '^GPT[-\\s]?5\\.6(\\s+Sol)?\\s+Pro$' },
];
const MODES = {
  full: { label: 'Full harness', short: 'Full harness', desc: 'ChatGPT can use your project files, commands, plans and workers through this app. Sending is automatic.' },
  browser: { label: 'Browser-only', short: 'Browser-only', desc: 'Plain ChatGPT chat. No local tools are offered.' },
  zero: { label: 'Zero Risk', short: 'Zero Risk', desc: 'The app never operates the ChatGPT page. It copies each prompt; you paste and send it yourself, then paste the reply back.' },
};

// ---------------------------------------------------------------- state
const DEFAULT_SETTINGS = {
  mode: 'full', model: 'current', effort: '', temporaryChats: true, theme: 'dark',
  perm: { read: true, write: 'ask', exec: 'ask', readOnly: false, workers: true, finish: true },
  chatsAtOnce: 2, maxRounds: 25, goalRounds: 8,
  push: { local: true, ntfy: false, ntfyServer: 'https://ntfy.sh', ntfyTopic: '', telegram: false, telegramChat: '', includeContent: false },
};
let S = load();
const ui = { sheetOpen: false, drawerOpen: false, search: '' };
const runtime = {}; // per chat: { abort, approvals, steer }
function load() {
  const raw = Native.kvGet('state');
  const s = raw ? J(raw) : {};
  s.settings = Object.assign({}, DEFAULT_SETTINGS, s.settings || {});
  s.settings.perm = Object.assign({}, DEFAULT_SETTINGS.perm, (s.settings || {}).perm || {});
  s.settings.push = Object.assign({}, DEFAULT_SETTINGS.push, (s.settings || {}).push || {});
  s.projects = s.projects || [{ id: 'scratch', name: 'Scratch', folder: 'projects/scratch', related: [] }];
  s.chats = s.chats || [];
  s.current = s.current || null;
  s.setup = s.setup || {};
  return s;
}
let saveTimer = null;
function save() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    for (const c of S.chats) if (c.items.length > 400) c.items = c.items.slice(-400);
    Native.kvSet('state', JSON.stringify(S));
  }, 200);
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
    workerName: opts.workerName || null, primed: false, started: false, pinned: false, goal: false, rounds: 0,
  };
  Native.mkdir(projectById(c.projectId).folder);
  S.chats.unshift(c);
  save();
  return c;
}
function push(chat, item) { item.id = item.id || uid(); item.t = Date.now(); chat.items.push(item); chat.updated = Date.now(); save(); renderIf(chat); return item; }
function renderIf(chat) { if (chat.id === S.current || chat.parent === S.current) render(); else renderDrawer(); }

// ---------------------------------------------------------------- harness protocol
function toolList(chat) {
  const p = S.settings.perm, t = [];
  if (p.read) t.push('read {path, from?, to?} — read a file (or list a folder); line numbers when from/to given',
    'find {path?, name?, text?} — find files by glob name and/or regex text');
  if (!p.readOnly && p.write !== 'off') t.push('write {path, content} — create or replace a file',
    'edit {path, old, new} — replace text that occurs exactly once');
  if (!p.readOnly && p.exec !== 'off') t.push('exec {command, cwd?, timeout?} — run a shell command (Android /system/bin/sh, toybox tools; no root)');
  t.push('ask_user_to_run {command, cwd?, expect} — hand the user a step only they can do; you get their reply',
    'update_plan {steps:[{text, status: pending|in_progress|completed}]} — show/refresh the task plan');
  if (p.workers && !chat.parent) t.push('agents {action: spawn|send|read|list, name?, task?, message?} — parallel workers with their own ChatGPT chat');
  if (p.finish) t.push('session_finish {summary} — say the task is complete');
  return t;
}
function preamble(chat) {
  const proj = projectById(chat.projectId);
  const rel = (proj.related || []).length ? '\nRelated folders (context only, read-only): ' + proj.related.join(', ') : '';
  return [
    'You are working through Chat Fusion, a tool harness running on the user\'s Android phone.',
    'Project folder: ' + proj.folder + ' (all paths are relative to the phone workspace; stay inside this project).' + rel,
    chat.parent ? 'You are worker "' + chat.workerName + '". Do your task, then call session_finish with a concise result.' : '',
    'To call tools, reply with one or more fenced code blocks tagged fusion-tool, each holding one JSON object, e.g.',
    '```fusion-tool\n{"tool":"read","path":"' + proj.folder + '/README.md"}\n```',
    'Then stop and wait. Results arrive in the next message as fusion-result blocks. Tools:',
    ...toolList(chat).map((s) => '- ' + s),
    'The user approves writes and commands when their settings ask for it. A denied call is final — do not retry it another way.',
  ].filter(Boolean).join('\n');
}
function parseTools(msg) {
  const calls = [];
  const tryAdd = (txt) => {
    const s = String(txt || '').trim();
    if (!s.startsWith('{')) return;
    try { const o = JSON.parse(s); if (o && typeof o.tool === 'string') calls.push(o); } catch (e) { /* not a call */ }
  };
  for (const c of (msg.code || [])) if (!c.lang || /fusion|tool|json/i.test(c.lang)) tryAdd(c.text);
  if (!calls.length) {
    const re = /```fusion-tool\s*\n([\s\S]*?)```/g;
    let m;
    while ((m = re.exec(msg.text || ''))) tryAdd(m[1]);
  }
  return calls;
}
function clipText(s, n) { s = String(s == null ? '' : s); return s.length > n ? s.slice(0, n) + '\n…[' + (s.length - n) + ' more chars cut]' : s; }
function inProject(chat, p) {
  const proj = projectById(chat.projectId);
  let path = String(p || '').replace(/^\/+/, '');
  if (!path || path === '.') return proj.folder;
  if (!path.startsWith(proj.folder) && !(proj.related || []).some((r) => path.startsWith(r))) path = proj.folder + '/' + path;
  return path;
}

// ---------------------------------------------------------------- tools
async function approve(chat, card, what) {
  const rt = rtOf(chat);
  const answer = new Promise((resolve) => { rt.approvals[card.id] = resolve; });
  card.state = 'wait'; card.approval = what; card.status = 'Needs your OK'; save(); renderIf(chat);
  notifyAll(chat, 'needs you', what);
  const ok = await answer;
  delete rt.approvals[card.id];
  delete card.approval; save();
  return ok;
}
async function runTool(chat, call) {
  const p = S.settings.perm, t = call.tool;
  const card = push(chat, { kind: 'tool', tool: t, args: call, state: 'run', status: 'Running' });
  const done = (res) => {
    card.state = res.ok === false ? 'err' : 'ok';
    card.status = res.ok === false ? 'Failed' : 'Done';
    card.result = clipText(JSON.stringify(res, null, 1), 4000);
    save(); renderIf(chat);
    return res;
  };
  try {
    switch (t) {
      case 'read':
        if (!p.read) return done({ ok: false, error: 'Read permission is off' });
        return done(J(Native.read(inProject(chat, call.path), call.from | 0, call.to | 0)));
      case 'list':
        return done(J(Native.list(inProject(chat, call.path))));
      case 'find':
        if (!p.read) return done({ ok: false, error: 'Read permission is off' });
        return done(J(Native.find(inProject(chat, call.path), call.name || '', call.text || '')));
      case 'write': case 'edit': {
        if (p.readOnly || p.write === 'off') return done({ ok: false, error: 'Writing is turned off in Settings' });
        const path = inProject(chat, call.path);
        if (p.write === 'ask' && !rtOf(chat).allowWrite && !(await approve(chat, card, (t === 'write' ? 'Write ' : 'Edit ') + path)))
          return done({ ok: false, error: 'The user denied this change' });
        card.state = 'run'; card.status = 'Running';
        return done(J(t === 'write' ? Native.write(path, String(call.content || '')) : Native.edit(path, String(call.old || ''), String(call.new || ''))));
      }
      case 'exec': {
        if (p.readOnly || p.exec === 'off') return done({ ok: false, error: 'Commands are turned off in Settings' });
        const cwd = inProject(chat, call.cwd);
        if (p.exec === 'ask' && !rtOf(chat).allowExec && !(await approve(chat, card, 'Run `' + call.command + '` in ' + cwd)))
          return done({ ok: false, error: 'The user denied this command' });
        card.state = 'run'; card.status = 'Running'; renderIf(chat);
        const cb = 'cb' + (++seq);
        openDock(cb, call.command);
        const res = await new Promise((resolve) => { pending.set(cb, resolve); Native.exec(cwd, String(call.command), call.timeout | 0 || 120, cb); });
        dockDone(cb, res);
        if (res.output != null) res.output = clipText(res.output, 12000);
        return done(res);
      }
      case 'ask_user_to_run': {
        const pendingAnswer = new Promise((resolve) => { rtOf(chat).approvals[card.id] = resolve; });
        card.kind = 'step'; card.state = 'wait'; card.status = 'Step for you';
        notifyAll(chat, 'needs you', 'A step for you: ' + call.command);
        save(); renderIf(chat);
        const answer = await pendingAnswer;
        delete rtOf(chat).approvals[card.id];
        return done(answer === false ? { ok: false, declined: true } : { ok: true, done: true, userNote: answer || '' });
      }
      case 'update_plan': {
        chat.items = chat.items.filter((i) => i.kind !== 'plan' && i !== card);
        push(chat, { kind: 'plan', steps: (call.steps || []).slice(0, 30) });
        return { ok: true };
      }
      case 'agents':
        return done(await agentsTool(chat, call));
      case 'session_finish':
        chat.finished = String(call.summary || 'Finished');
        return done({ ok: true });
      default:
        return done({ ok: false, error: 'Unknown tool ' + t });
    }
  } catch (e) {
    return done({ ok: false, error: String(e && e.message || e) });
  }
}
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

// ---------------------------------------------------------------- turn engine
function rtOf(chat) { return runtime[chat.id] || (runtime[chat.id] = { abort: false, approvals: {}, steer: [] }); }
const pageOf = (chat) => 'chat-' + chat.id;
function chatUrl() { return 'https://chatgpt.com/' + (S.settings.temporaryChats ? '?temporary-chat=true' : ''); }

async function waitSlot(chat) {
  const busy = () => S.chats.filter((c) => c !== chat && c.status === 'running').length;
  if (busy() < S.settings.chatsAtOnce) return;
  chat.status = 'queued'; renderIf(chat);
  while (busy() >= S.settings.chatsAtOnce && !rtOf(chat).abort) await sleep(1000);
}
async function ensureReady(chat) {
  const id = pageOf(chat);
  for (let i = 0; i < 60; i++) {
    const st = await page.status(id);
    if (st.ok && st.composer) return st;
    if (st.ok && i > 8 && !st.composer && /auth|login/.test(st.url || '')) break;
    await sleep(1000);
  }
  throw new Error('ChatGPT is not signed in on this phone. Open Setup → Sign in to ChatGPT.');
}
function startTurn(chat, text) { runTurn(chat, text).catch((e) => failChat(chat, e)); }
function failChat(chat, e) {
  chat.status = 'error';
  push(chat, { kind: 'note', text: '⚠ ' + (e && e.message || e), error: true });
  notifyAll(chat, 'failed', String(e && e.message || e));
}

async function runTurn(chat, text) {
  const rt = rtOf(chat);
  rt.abort = false;
  if (chat.mode === 'zero') return zeroRiskPrepare(chat, text);
  push(chat, { kind: 'user', text });
  if (chat.title === 'New chat') chat.title = text.split('\n')[0].slice(0, 48);
  await waitSlot(chat);
  chat.status = 'running'; chat.finished = null; chat.rounds = 0; renderIf(chat);
  if (!chat.started) {
    page.load(pageOf(chat), chatUrl());
    await sleep(1500);
  }
  await ensureReady(chat);
  if (!chat.started) {
    chat.started = true;
    const m = MODELS.find((x) => x.id === chat.model);
    if (m && m.id !== 'current') {
      await page.selectModel(pageOf(chat), { label: m.label, pattern: m.pattern }, chat.effort);
      const res = await pollModel(chat);
      push(chat, { kind: 'note', text: res.status === 'selected' ? 'Model: ' + m.label + (res.effort ? ' · ' + res.effort : '')
        : '⚠ ' + m.label + ' not selected (' + (res.reason || res.status) + '). Using ChatGPT\'s current model.' });
    }
  }
  let payload = text;
  if (chat.mode === 'full' && !chat.primed) { payload = preamble(chat) + '\n\n---\nTask:\n' + text; chat.primed = true; }
  let goalLeft = chat.goal ? S.settings.goalRounds : 0;
  for (;;) {
    const reply = await sendAndWait(chat, payload);
    if (rt.abort) break;
    const calls = chat.mode === 'full' ? parseTools(reply) : [];
    if (calls.length) {
      if (++chat.rounds > S.settings.maxRounds) { push(chat, { kind: 'note', text: 'Stopped after ' + S.settings.maxRounds + ' tool rounds (Settings → Limits).' }); break; }
      const results = [];
      for (const call of calls.slice(0, 8)) {
        if (rt.abort) break;
        const r = await runTool(chat, call);
        results.push('```fusion-result\n' + JSON.stringify({ tool: call.tool, result: r }) + '\n```');
      }
      if (rt.abort) break;
      payload = results.join('\n');
      if (rt.steer.length) payload += '\n\nUser correction (sent while you worked): ' + rt.steer.splice(0).join('\n');
      if (chat.finished && !rt.steer.length) break;
      continue;
    }
    if (rt.steer.length) { payload = rt.steer.splice(0).join('\n'); push(chat, { kind: 'user', text: payload }); continue; }
    if (goalLeft-- > 0 && !chat.finished) { payload = 'Continue toward the goal. Call session_finish when it is fully done.'; push(chat, { kind: 'note', text: 'Goal: continuing (' + goalLeft + ' rounds left)' }); continue; }
    break;
  }
  chat.status = rt.abort ? 'idle' : 'done';
  chat.recovery = null;
  if (chat.finished) push(chat, { kind: 'note', text: '✓ Finished: ' + chat.finished });
  save(); renderIf(chat);
  if (!rt.abort) notifyAll(chat, 'finished', chat.finished || lastAssistant(chat));
}
async function pollModel(chat) {
  for (let i = 0; i < 12; i++) {
    await sleep(400);
    const st = await page.status(pageOf(chat));
    if (st.modelResult && st.modelResult.status !== 'running') return st.modelResult;
  }
  return { status: 'timeout', reason: 'picker did not respond' };
}
async function sendAndWait(chat, text) {
  const id = pageOf(chat), rt = rtOf(chat);
  let sent = await page.send(id, text);
  for (let i = 0; !sent.ok && i < 20 && /still answering/.test(sent.error || ''); i++) { await sleep(1000); sent = await page.send(id, text); }
  if (!sent.ok) throw new Error(sent.error || 'Could not send');
  const baseline = sent.baseline;
  let item = null, lastText = '', stable = 0, lastProgress = Date.now(), attempts = 0;
  for (;;) {
    await sleep(900);
    if (rt.abort) { await page.stop(id); return { text: '', code: [] }; }
    const st = await page.status(id);
    if (!st.ok) continue;
    if (st.send && st.send.status === 'failed') throw new Error(st.send.error || 'Send failed');
    if (st.assistantCount > baseline && st.last) {
      if (!item) item = push(chat, { kind: 'assistant', text: '', streaming: true });
      if (st.last.text !== lastText) { lastText = st.last.text; item.text = lastText; stable = 0; lastProgress = Date.now(); renderIf(chat); }
      else stable++;
      if (!st.busy && (st.lastComplete || stable >= 3)) {
        item.streaming = false; item.text = st.last.text; save(); renderIf(chat);
        if (chat.recovery) chat.recovery = null;
        return st.last;
      }
    } else if (st.busy) lastProgress = Date.now();
    if (Date.now() - lastProgress > 75000) {
      // Why-stuck row: record each recovery step so the user can see what was tried.
      chat.recovery = chat.recovery || { since: lastProgress, steps: [] };
      attempts++;
      if (attempts === 1) { chat.recovery.steps.push({ t: Date.now(), s: 'Re-read the ChatGPT page' }); }
      else if (attempts === 2) { chat.recovery.steps.push({ t: Date.now(), s: 'Reloaded the ChatGPT page' }); page.load(id, st.url || chatUrl()); }
      else { chat.recovery.steps.push({ t: Date.now(), s: 'Stopped trying — open the ChatGPT page to check' }); chat.recovery.gaveUp = true; save(); renderIf(chat); throw new Error('No reply from ChatGPT'); }
      lastProgress = Date.now(); save(); renderIf(chat);
    }
  }
}

// Zero Risk: the app prepares text, the user carries it to and from ChatGPT.
function zeroRiskPrepare(chat, text) {
  push(chat, { kind: 'user', text });
  if (chat.title === 'New chat') chat.title = text.split('\n')[0].slice(0, 48);
  let prompt = text;
  if (!chat.primed) { prompt = preamble(chat) + '\n\n---\nTask:\n' + text; chat.primed = true; }
  Native.copy(prompt);
  push(chat, { kind: 'zero', prompt, state: 'waiting' });
  chat.status = 'waiting'; save(); renderIf(chat);
}
async function zeroRiskReply(chat, text) {
  push(chat, { kind: 'assistant', text });
  const calls = parseTools({ text, code: [] });
  if (!calls.length) { chat.status = 'done'; save(); renderIf(chat); return; }
  chat.status = 'running';
  const out = [];
  for (const c of calls.slice(0, 8)) out.push('```fusion-result\n' + JSON.stringify({ tool: c.tool, result: await runTool(chat, c) }) + '\n```');
  const prompt = out.join('\n');
  Native.copy(prompt);
  push(chat, { kind: 'zero', prompt, state: 'waiting', results: true });
  chat.status = 'waiting'; save(); renderIf(chat);
}

async function compactAndResume(chat) {
  if (chat.status === 'running') return toast('Wait for the chat to finish first');
  toast('Asking for a checkpoint…');
  chat.status = 'running'; renderIf(chat);
  try {
    await ensureReady(chat);
    const r = await sendAndWait(chat, 'Write a compact checkpoint for continuing this work in a fresh chat: goal, decisions, files touched, current state, next steps. Plain text, no tool calls.');
    chat.status = 'done';
    const fresh = newChat({ title: chat.title + ' (resumed)', projectId: chat.projectId, mode: chat.mode, model: chat.model, effort: chat.effort });
    fresh.resumeFrom = chat.id;
    S.current = fresh.id;
    push(fresh, { kind: 'note', text: 'Resumed from “' + chat.title + '”. The checkpoint is sent with your first message.' });
    fresh.checkpoint = r.text;
    save(); render();
  } catch (e) { failChat(chat, e); }
}

// ---------------------------------------------------------------- notifications
function notifyAll(chat, what, detail) {
  const p = S.settings.push;
  const title = (p.includeContent ? chat.title : 'A chat') + ' ' + what;
  const body = p.includeContent ? clipText(detail || '', 300) : 'Open Chat Fusion to see it.';
  if (p.local) Native.notify(title, body);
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

function stopChat(chat) {
  const rt = rtOf(chat);
  rt.abort = true;
  for (const [k, fn] of Object.entries(rt.approvals)) { fn(false); delete rt.approvals[k]; }
  if (chat.mode !== 'zero') page.stop(pageOf(chat));
  chat.status = 'idle'; save(); renderIf(chat);
}

// ---------------------------------------------------------------- rendering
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
function fmtTime(t) { const d = new Date(t); return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }); }
function richText(text) {
  // Show fenced blocks as code; everything else as plain text (no HTML from the page is ever inserted).
  const parts = String(text || '').split(/```([\w-]*)\n?([\s\S]*?)(?:```|$)/g);
  const out = [];
  for (let i = 0; i < parts.length; i += 3) {
    if (parts[i]) out.push(document.createTextNode(parts[i]));
    if (parts[i + 2] != null && i + 2 < parts.length) {
      const tool = /fusion-(tool|result)/.test(parts[i + 1]) ? (J(parts[i + 2]).tool || '') : null;
      out.push(tool != null ? h('span', { class: 'kbd' }, (parts[i + 1] === 'fusion-result' ? '↩ result ' : '🔧 ') + tool) : h('pre', {}, parts[i + 2]));
    }
  }
  return out;
}
function modelLabel(c) {
  const m = MODELS.find((x) => x.id === (c ? c.model : S.settings.model)) || MODELS[0];
  const e = c ? c.effort : S.settings.effort;
  return m.id === 'current' ? 'Model' : m.label.replace('GPT-', '') + (e ? ' · ' + e : '') + ' (Web)';
}
const STATUS_TEXT = { idle: '', running: 'Working…', queued: 'Queued (chats at once limit)', waiting: 'Waiting for you', done: 'Done', error: 'Failed' };

function render() {
  const c = current();
  document.documentElement.classList.toggle('light', S.settings.theme === 'light');
  $('#chatTitle').textContent = c ? c.title : 'New chat';
  const proj = projectById(c ? c.projectId : S.projects[0].id);
  $('#chatSub').textContent = proj.name + (c && STATUS_TEXT[c.status] ? ' · ' + STATUS_TEXT[c.status] : '') + (c && c.parent ? ' · worker' : '');
  $('#btnModel').textContent = modelLabel(c);
  const mode = c ? c.mode : S.settings.mode;
  const mb = $('#btnMode');
  mb.textContent = '● ' + MODES[mode].short;
  mb.className = 'chip mode ' + (mode === 'zero' ? 'zero' : mode === 'browser' ? 'browser' : '');
  const workers = c ? S.chats.filter((w) => w.parent === c.id) : [];
  $('#workerCount').textContent = workers.filter((w) => w.status === 'running').length + '/' + workers.length;
    const toks = c ? c.items.reduce((n, i) => n + (i.text || i.prompt || i.result || '').length, 0) / 4 : 0;
  $('#ctxMeter').textContent = c ? '~' + (toks < 1000 ? Math.round(toks) : (toks / 1000).toFixed(1) + 'k') + ' tokens' : '';
  const send = $('#btnSend');
  const running = c && (c.status === 'running' || c.status === 'queued');
  send.classList.toggle('stop', !!running && !$('#input').value.trim());
  send.textContent = running && !$('#input').value.trim() ? '■' : '↑';
  $('#input').placeholder = running ? 'Send a correction while it works…' : mode === 'zero' && c && c.status === 'waiting' ? 'Paste ChatGPT\'s reply here…' : 'Ask ChatGPT to work on your project…';
  renderStuck(c);
  renderTimeline(c);
  renderDrawer();
}
function renderStuck(c) {
  const row = $('#stuckRow');
  if (!c || !c.recovery) { row.classList.add('hidden'); return; }
  row.classList.remove('hidden');
  row.classList.toggle('amber', !!c.recovery.gaveUp);
  row.replaceChildren(h('details', {}, h('summary', {}, (c.recovery.gaveUp ? 'Stuck since ' : 'Waiting for ChatGPT since ') + fmtTime(c.recovery.since) + ' · ' + c.recovery.steps.length + ' recovery step(s)'),
    h('ol', {}, c.recovery.steps.map((s) => h('li', {}, fmtTime(s.t) + ' — ' + s.s)))));
}
function renderTimeline(c) {
  const tl = $('#timeline');
  const atBottom = tl.scrollHeight - tl.scrollTop - tl.clientHeight < 80;
  tl.replaceChildren();
  if (!c || !c.items.length) { tl.append(emptyState()); return; }
  for (const it of c.items) tl.append(renderItem(c, it));
  if (atBottom || c.status === 'running') tl.scrollTop = tl.scrollHeight;
}
function emptyState() {
  const mode = (current() || S.settings).mode;
  const tips = mode === 'browser' ? ['Explain how Android scoped storage works', 'Draft a release note for my app']
    : ['Create a Python script that renames photos by date, then run it', 'Read README.md and make a task plan', 'Split this into two workers: tests and docs'];
  return h('div', { class: 'empty' }, h('div', { class: 'big' }, '◆'), h('h3', {}, 'Your ChatGPT, on steroids, in your pocket'),
    h('div', {}, MODES[mode].desc),
    !S.setup.signedIn ? h('div', { class: 'warn', style: 'margin-top:10px' }, 'Not signed in yet — open Setup first.') : null,
    h('div', { class: 'suggest' }, tips.map((t) => h('button', { onclick: () => { $('#input').value = t; $('#input').focus(); } }, t))));
}
function renderItem(c, it) {
  switch (it.kind) {
    case 'user': return h('div', { class: 'msg user' }, it.text);
    case 'assistant': return h('div', { class: 'msg assistant' }, h('div', { class: 'who' }, 'ChatGPT' + (it.streaming ? ' · writing…' : '')), richText(it.text));
    case 'note': return h('div', { class: 'note', style: it.error ? 'color:var(--red)' : '' }, it.text);
    case 'plan': return h('div', { class: 'card plan' }, h('div', { class: 'card-head' }, h('span', { class: 'tag' }, 'plan'), 'Task plan',
      h('span', { class: 'state' }, it.steps.filter((s) => s.status === 'completed').length + '/' + it.steps.length)),
      h('ol', {}, it.steps.map((s) => h('li', { class: s.status || 'pending' }, s.text))));
    case 'worker': {
      const w = chatById(it.workerId);
      return h('div', { class: 'card worker' }, h('div', { class: 'card-head' }, h('span', { class: 'tag' }, 'worker'), it.name,
        h('span', { class: 'state ' + (w && w.status === 'done' ? 'ok' : w && w.status === 'error' ? 'err' : 'wait') }, w ? STATUS_TEXT[w.status] || w.status : 'gone')),
        h('div', { class: 'meta' }, it.task), h('div', { class: 'actions' }, h('button', { class: 'link', onclick: () => openChat(it.workerId) }, 'Open worker')));
    }
    case 'zero': return renderZero(c, it);
    case 'tool': case 'step': return renderTool(c, it);
  }
  return h('div');
}
function argSummary(it) {
  const a = it.args || {};
  return a.command || a.path || (a.action ? a.action + ' ' + (a.name || '') : '') || a.summary || '';
}
function renderTool(c, it) {
  const isStep = it.kind === 'step';
  const card = h('div', { class: 'card ' + (isStep ? 'step' : '') + (it.approval ? ' approval' : '') },
    h('div', { class: 'card-head' }, h('span', { class: 'tag' }, isStep ? 'step for you' : it.tool), h('span', {}, ''),
      h('span', { class: 'state ' + it.state }, it.status)),
    h('div', { class: 'meta' }, argSummary(it)));
  if (isStep && it.args) {
    card.append(h('pre', {}, it.args.command || ''), h('div', { class: 'meta' }, 'Folder: ' + (it.args.cwd || projectById(c.projectId).folder) + (it.args.expect ? ' · Expect: ' + it.args.expect : '')));
  }
  const resolver = rtOf(c).approvals[it.id];
  if (resolver && it.approval) {
    card.append(h('div', { class: 'meta warn' }, it.approval), h('div', { class: 'actions' },
      h('button', { class: 'primary small', onclick: () => resolver(true) }, 'Allow'),
      h('button', { class: 'secondary', onclick: () => { if (it.tool === 'exec') rtOf(c).allowExec = true; else rtOf(c).allowWrite = true; resolver(true); } }, 'Allow for this chat'),
      h('button', { class: 'danger', onclick: () => resolver(false) }, 'Deny')));
  } else if (resolver && isStep) {
    const note = h('input', { placeholder: 'What did you see? (optional)', style: 'flex:1;min-width:140px;padding:8px;border-radius:9px;border:1px solid var(--line);background:var(--panel2)' });
    card.append(h('div', { class: 'actions' }, h('button', { class: 'secondary', onclick: () => Native.copy(it.args.command || '') }, 'Copy'), note,
      h('button', { class: 'primary small', onclick: () => resolver(note.value || 'done') }, 'Mark as done'),
      h('button', { class: 'danger', onclick: () => resolver(false) }, 'Decline')));
  }
  if (it.result) card.append(h('details', {}, h('summary', {}, 'Result'), h('pre', {}, it.result)));
  return card;
}
function renderZero(c, it) {
  const active = c.status === 'waiting' && it === c.items.filter((i) => i.kind === 'zero').pop();
  return h('div', { class: 'card zero' }, h('div', { class: 'card-head' }, h('span', { class: 'tag' }, 'zero risk'),
    it.results ? 'Tool results copied' : 'Prompt copied', h('span', { class: 'state wait' }, active ? 'Your turn' : 'Sent')),
    h('div', { class: 'meta' }, 'Paste it into ChatGPT yourself and send it. The app does not read or operate the page.'),
    h('details', {}, h('summary', {}, 'Show text (' + it.prompt.length + ' chars)'), h('pre', {}, clipText(it.prompt, 3000))),
    active ? h('div', { class: 'actions' },
      h('button', { class: 'secondary', onclick: () => { Native.copy(it.prompt); toast('Copied again'); } }, 'Copy again'),
      h('button', { class: 'secondary', onclick: () => page.show('zero-manual', 'ChatGPT (you send)') }, 'Open ChatGPT'),
      h('button', { class: 'primary small', onclick: () => { const t = Native.paste(); if (!t.trim()) return toast('Clipboard is empty'); zeroRiskReply(c, t); } }, 'Paste reply')) : null);
}
function groupLabel(t) {
  const d = new Date(t), now = new Date(), day = 864e5;
  const diff = Math.floor((new Date(now.toDateString()) - new Date(d.toDateString())) / day);
  return diff <= 0 ? 'Today' : diff === 1 ? 'Yesterday' : diff < 7 ? 'Previous 7 days' : diff < 30 ? 'Previous 30 days' : 'Older';
}
function renderDrawer() {
  const pl = $('#projectList');
  const q = ui.search.toLowerCase();
  pl.replaceChildren(...S.projects.map((p) => h('div', { class: 'row' + (ui.project === p.id ? ' active' : ''), onclick: () => { ui.project = ui.project === p.id ? null : p.id; renderDrawer(); } },
    h('span', {}, '📁'), h('span', { class: 'name' }, p.name), h('span', { class: 'badge' }, S.chats.filter((c) => c.projectId === p.id && !c.parent).length),
    h('span', { class: 'more', onclick: (e) => { e.stopPropagation(); projectSheet(p); } }, '⋯'))));
  const list = $('#chatList');
  list.replaceChildren();
  const chats = S.chats.filter((c) => !c.parent && (!ui.project || c.projectId === ui.project) && (!q || c.title.toLowerCase().includes(q)))
    .sort((a, b) => (b.pinned - a.pinned) || (b.updated - a.updated));
  let last = '';
  for (const c of chats) {
    const g = c.pinned ? 'Pinned' : groupLabel(c.updated);
    if (g !== last) { list.append(h('div', { class: 'section-label' }, g)); last = g; }
    const dot = { running: 'run', queued: 'wait', waiting: 'wait', error: 'err', done: 'done' }[c.status] || '';
    list.append(h('div', { class: 'row' + (c.id === S.current ? ' active' : ''), onclick: () => openChat(c.id) },
      h('span', { class: 'dot ' + dot }), h('span', { class: 'name' }, c.title),
      h('span', { class: 'badge' }, c.mode === 'zero' ? 'ZR' : c.mode === 'browser' ? 'web' : ''),
      h('span', { class: 'more', onclick: (e) => { e.stopPropagation(); chatMenu(c); } }, '⋯')));
  }
  if (!chats.length) list.append(h('div', { class: 'note', style: 'margin-top:20px' }, 'No chats yet'));
}
function openChat(id) { S.current = id; save(); toggleDrawer(false); render(); }
function toggleDrawer(open) {
  ui.drawerOpen = open;
  $('#drawer').classList.toggle('open', open);
  $('#scrim').classList.toggle('show', open || ui.sheetOpen);
}
function openSheet(title, body) {
  $('#sheetTitle').textContent = title;
  $('#sheetBody').replaceChildren(...[].concat(body).filter((x) => x != null && x !== false));
  ui.sheetOpen = true;
  $('#sheet').classList.add('open'); $('#scrim').classList.add('show');
}
function closeSheet() { ui.sheetOpen = false; $('#sheet').classList.remove('open'); $('#scrim').classList.toggle('show', ui.drawerOpen); }
let toastTimer;
function toast(t) { const el = $('#toast'); el.textContent = t; el.classList.remove('hidden'); clearTimeout(toastTimer); toastTimer = setTimeout(() => el.classList.add('hidden'), 2600); }

// ---------------------------------------------------------------- sheets
function target() { return current() && current().items.length === 0 ? current() : null; }
function modelSheet() {
  const c = current();
  const holder = c && !c.started ? c : null; // the model is fixed once a chat started, like the desktop apps
  const cur = holder || S.settings;
  const groups = {};
  for (const m of MODELS) (groups[m.group] = groups[m.group] || []).push(m);
  const body = [];
  if (c && c.started) body.push(h('div', { class: 'small-dim' }, 'This chat keeps ' + modelLabel(c) + '. Changes apply to new chats.'));
  for (const [g, ms] of Object.entries(groups)) {
    body.push(h('div', { class: 'group' }, g));
    for (const m of ms) {
      const sel = (c && c.started ? S.settings.model : cur.model) === m.id;
      body.push(h('button', { class: 'opt' + (sel ? ' sel' : ''), onclick: () => {
        (holder || S.settings).model = m.id; S.settings.model = m.id;
        if (!m.efforts.includes((holder || S.settings).effort)) { (holder || S.settings).effort = m.efforts[m.efforts.length > 2 ? 2 : 0] || ''; S.settings.effort = (holder || S.settings).effort; }
        save(); render(); modelSheet();
      } }, h('span', { class: 't' }, m.id === 'current' ? m.label : m.label + ' (Web)', h('small', {}, m.efforts.length ? 'Effort: ' + m.efforts.join(' · ') : m.id === 'current' ? 'Do not touch the picker' : 'Pro reasoning')), sel ? h('span', { class: 'check' }, '✓') : null));
    }
  }
  const m = MODELS.find((x) => x.id === S.settings.model);
  if (m && m.efforts.length) {
    body.splice(1, 0, h('div', { class: 'group' }, 'Effort for ' + m.label), h('div', { class: 'seg' }, m.efforts.map((e) => h('button', { class: S.settings.effort === e ? 'sel' : '', onclick: () => { S.settings.effort = e; if (holder) holder.effort = e; save(); render(); modelSheet(); } }, e))));
  }
  body.push(h('div', { class: 'small-dim', style: 'margin-top:10px' }, 'The app selects these in ChatGPT\'s own picker before the first message and says if your account does not offer one. Usage limits of your ChatGPT plan apply.'));
  openSheet('Model & effort', body);
}
function modeSheet() {
  const c = current();
  const cur = c && !c.primed ? c.mode : S.settings.mode;
  openSheet('Mode', [
    ...Object.entries(MODES).map(([k, m]) => h('button', { class: 'opt' + (cur === k ? ' sel' : ''), onclick: () => {
      S.settings.mode = k; if (c && !c.primed && !c.items.length) c.mode = k; save(); render(); closeSheet();
    } }, h('span', { class: 't' }, m.label, h('small', {}, m.desc)), cur === k ? h('span', { class: 'check' }, '✓') : null)),
    c && c.primed ? h('div', { class: 'small-dim' }, 'This chat already started in ' + MODES[c.mode].label + '. The choice applies to new chats.') : null,
    h('div', { class: 'switch' }, h('span', { class: 't' }, 'Goal mode for this chat', h('small', {}, 'Keep going on unfinished work, up to ' + S.settings.goalRounds + ' rounds, until ChatGPT calls session_finish.')),
      h('input', { type: 'checkbox', checked: !!(c && c.goal), onchange: (e) => { if (c) { c.goal = e.target.checked; save(); } } })),
  ]);
}
function chatMenu(c) {
  const projects = S.projects.filter((p) => p.id !== c.projectId);
  openSheet(c.title, [
    h('button', { class: 'opt', onclick: () => { c.pinned = !c.pinned; save(); render(); closeSheet(); } }, h('span', { class: 't' }, c.pinned ? 'Unpin' : 'Pin to top')),
    h('button', { class: 'opt', onclick: () => renameSheet(c) }, h('span', { class: 't' }, 'Rename')),
    c.mode !== 'zero' ? h('button', { class: 'opt', onclick: () => { closeSheet(); page.show(pageOf(c), c.title); } }, h('span', { class: 't' }, 'Open its ChatGPT page', h('small', {}, 'See or fix the live conversation'))) : null,
    c.mode !== 'zero' ? h('button', { class: 'opt', onclick: () => { closeSheet(); compactAndResume(c); } }, h('span', { class: 't' }, 'Compact & Resume', h('small', {}, 'Carry a checkpoint into a fresh chat'))) : null,
    h('div', { class: 'group' }, 'Move to project'),
    ...projects.map((p) => h('button', { class: 'opt', onclick: () => {
      const from = c.projectId; c.projectId = p.id; save(); render(); closeSheet();
      toastUndo('Moved to ' + p.name, () => { c.projectId = from; save(); render(); });
    } }, h('span', { class: 't' }, '📁 ' + p.name))),
    h('div', { class: 'group' }, ''),
    h('button', { class: 'opt', style: 'color:var(--red)', onclick: () => {
      stopChat(c); page.close(pageOf(c));
      S.chats = S.chats.filter((x) => x !== c && x.parent !== c.id);
      if (S.current === c.id) S.current = null; save(); render(); closeSheet();
    } }, h('span', { class: 't' }, 'Delete chat')),
  ]);
}
function toastUndo(text, undo) {
  const el = $('#toast');
  el.replaceChildren(text + '  ', h('button', { class: 'link', onclick: () => { undo(); el.classList.add('hidden'); } }, 'Undo'));
  el.classList.remove('hidden'); clearTimeout(toastTimer); toastTimer = setTimeout(() => el.classList.add('hidden'), 4500);
}
function renameSheet(c) {
  const inp = h('input', { value: c.title });
  openSheet('Rename chat', [h('label', { class: 'field' }, 'Name', inp), h('button', { class: 'primary', onclick: () => { c.title = inp.value.trim() || c.title; save(); render(); closeSheet(); } }, 'Save')]);
}
function projectSheet(p) {
  p = p || null;
  const name = h('input', { value: p ? p.name : '', placeholder: 'My app' });
  const rel = h('textarea', { rows: 3, placeholder: 'projects/shared-lib' }, p ? (p.related || []).join('\n') : '');
  openSheet(p ? 'Project: ' + p.name : 'New project', [
    h('label', { class: 'field' }, 'Name', name),
    p ? h('div', { class: 'small-dim' }, 'Folder: ', h('span', { class: 'kbd' }, p.folder)) : h('div', { class: 'small-dim' }, 'A folder is created in the app workspace. ChatGPT works only inside it.'),
    h('label', { class: 'field' }, 'Related folders (context only — never the working folder, never more access)', rel),
    h('button', { class: 'primary', onclick: () => {
      const n = name.value.trim(); if (!n) return toast('Name it first');
      const related = rel.value.split('\n').map((s) => s.trim()).filter(Boolean);
      if (p) { p.name = n; p.related = related; }
      else { const slug = n.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || uid(); const np = { id: uid(), name: n, folder: 'projects/' + slug, related }; Native.mkdir(np.folder); S.projects.push(np); }
      save(); render(); closeSheet();
    } }, 'Save'),
  ]);
}
function workersSheet() {
  const c = current();
  const ws = c ? S.chats.filter((w) => w.parent === c.id) : [];
  openSheet('Workers', [
    h('div', { class: 'small-dim' }, 'ChatGPT can split independent jobs across workers. Each keeps its own ChatGPT chat and context. Up to ' + (Native.pageLimit() - 1) + ' run beside this chat.'),
    ...(ws.length ? ws.map((w) => h('button', { class: 'opt', onclick: () => { closeSheet(); openChat(w.id); } },
      h('span', { class: 'dot ' + ({ running: 'run', done: 'done', error: 'err' }[w.status] || '') }),
      h('span', { class: 't' }, w.workerName, h('small', {}, (STATUS_TEXT[w.status] || w.status) + ' · ' + clipText(w.finished || lastAssistant(w) || '', 90))))) : [h('div', { class: 'note', style: 'margin:20px 0' }, 'No workers in this chat yet.')]),
    c && c.parent ? h('button', { class: 'secondary', onclick: () => { closeSheet(); openChat(c.parent); } }, '← Back to the parent chat') : null,
  ]);
}
function filesSheet(dir) {
  const c = current();
  const proj = projectById(c ? c.projectId : S.projects[0].id);
  dir = dir || proj.folder;
  Native.mkdir(proj.folder);
  const r = J(Native.list(dir));
  const rows = (r.entries || []).sort((a, b) => (b.dir - a.dir) || a.name.localeCompare(b.name)).map((e) => h('div', { class: 'file-row', onclick: () => {
    const path = dir + '/' + e.name;
    if (e.dir) return filesSheet(path);
    const f = J(Native.read(path, 0, 0));
    openSheet(e.name, [h('div', { class: 'small-dim' }, path + ' · ' + e.size + ' bytes'), h('pre', { style: 'white-space:pre-wrap' }, f.ok ? f.text : f.error),
      h('div', { class: 'actions', style: 'display:flex;gap:8px;margin-top:10px' }, h('button', { class: 'secondary', onclick: () => filesSheet(dir) }, '← Back'), h('button', { class: 'secondary', onclick: () => { Native.copy(f.text || ''); toast('Copied'); } }, 'Copy'))]);
  } }, h('span', {}, e.dir ? '📁' : '📄'), h('span', { class: 'n' }, e.name), h('span', { class: 's' }, e.dir ? '' : e.size + ' B')));
  const term = h('input', { placeholder: 'ls -la', style: 'font-family:ui-monospace,monospace' });
  openSheet('Files — ' + proj.name, [
    h('div', { class: 'small-dim' }, h('span', { class: 'kbd' }, dir), dir !== proj.folder ? h('button', { class: 'link', onclick: () => filesSheet(dir.split('/').slice(0, -1).join('/')) }, '↑ Up') : null),
    ...(rows.length ? rows : [h('div', { class: 'note', style: 'margin:16px 0' }, 'Empty folder')]),
    h('div', { class: 'group' }, 'Terminal (you run it)'),
    h('div', { style: 'display:flex;gap:8px' }, term, h('button', { class: 'primary small', onclick: async () => {
      const cb = 'cb' + (++seq); openDock(cb, term.value); closeSheet();
      const res = await new Promise((resolve) => { pending.set(cb, resolve); Native.exec(dir, term.value, 120, cb); });
      dockDone(cb, res);
    } }, 'Run')),
  ]);
}
function setupSheet() {
  const st = S.setup;
  const step = (done, title, sub, action) => h('li', { class: done ? 'done' : '' }, h('div', { class: 't' }, title, h('small', {}, sub), action || null));
  openSheet('Setup', [h('ol', { class: 'steps' },
    step(st.signedIn, 'Sign in to ChatGPT', 'Opens chatgpt.com inside the app. Your session stays on this phone. Use email sign-in: Google blocks its sign-in inside embedded browsers.',
      h('button', { class: 'primary small', style: 'margin-top:6px', onclick: () => { closeSheet(); page.show('setup', 'Sign in to ChatGPT'); } }, 'Open ChatGPT')),
    step(st.smoke, 'Run the browser smoke test', st.smokeText || 'Checks that the composer, send button and model picker are reachable.',
      h('button', { class: 'secondary', style: 'margin-top:6px', onclick: runSmoke }, 'Run test')),
    step(true, 'Choose a project folder', 'Projects live in the app workspace: ' + Native.workspaceRoot(), h('button', { class: 'link', onclick: () => projectSheet() }, '+ New project')),
    step(st.access, 'Choose access', 'Read, write, commands and workers. Writes and commands ask first by default.', h('button', { class: 'link', onclick: () => { st.access = true; save(); settingsSheet(); } }, 'Review access')),
    step(st.model, 'Pick a mode and model', 'Full harness for coding, Browser-only for plain chat, Zero Risk to paste yourself.', h('button', { class: 'link', onclick: () => { st.model = true; save(); modelSheet(); } }, 'Choose model')),
    step(st.push, 'Phone notifications (optional)', 'ntfy or your own Telegram bot.', h('button', { class: 'link', onclick: () => { st.push = true; save(); notifySheet(); } }, 'Set up'))),
  h('div', { class: 'small-dim', style: 'margin-top:12px' }, 'Independent app. Not affiliated with OpenAI. Your plan\'s limits and OpenAI\'s terms apply; supervise automation.')]);
}
async function runSmoke() {
  S.setup.smokeText = 'Running…'; setupSheet();
  await sleep(300);
  const r = await page.smoke('setup');
  S.setup.signedIn = !!r.signedIn;
  S.setup.smoke = !!(r.signedIn && r.composer && r.sendButton);
  S.setup.smokeText = r.ok ? ['Signed in: ' + (r.signedIn ? 'yes' : 'no'), 'composer: ' + (r.composer ? 'found' : 'missing'), 'send: ' + (r.sendButton ? 'found' : 'not yet (appears after typing)'), 'model picker: ' + (r.modelPicker ? 'found' : 'missing')].join(' · ') : 'Failed: ' + r.error;
  save(); setupSheet();
}
function settingsSheet() {
  const p = S.settings.perm;
  const sw = (label, sub, get, set) => h('div', { class: 'switch' }, h('span', { class: 't' }, label, h('small', {}, sub)), h('input', { type: 'checkbox', checked: !!get(), onchange: (e) => { set(e.target.checked); save(); render(); } }));
  const seg = (label, val, opts, set) => [h('div', { class: 'group' }, label), h('div', { class: 'seg' }, opts.map(([k, l]) => h('button', { class: val === k ? 'sel' : '', onclick: () => { set(k); save(); settingsSheet(); } }, l)))];
  const num = (label, val, set, min, max) => h('label', { class: 'field' }, label, h('input', { type: 'number', min, max, value: val, onchange: (e) => { set(Math.max(min, Math.min(max, e.target.value | 0))); save(); } }));
  openSheet('Settings', [
    h('div', { class: 'group' }, 'Access'),
    sw('Read files', 'read and find in the project folder', () => p.read, (v) => { p.read = v; }),
    sw('Read-only mode', 'Blocks every write and command', () => p.readOnly, (v) => { p.readOnly = v; }),
    ...seg('File changes', p.write, [['ask', 'Ask me'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.write = v; }),
    ...seg('Commands', p.exec, [['ask', 'Ask me'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.exec = v; }),
    sw('Workers', 'Let ChatGPT split work across parallel chats', () => p.workers, (v) => { p.workers = v; }),
    sw('Session finish', 'ChatGPT says when a task is done', () => p.finish, (v) => { p.finish = v; }),
    h('div', { class: 'group' }, 'Limits'),
    num('Chats at once (so a busy day does not burn your usage in one burst)', S.settings.chatsAtOnce, (v) => { S.settings.chatsAtOnce = v; }, 1, 5),
    num('Tool rounds per message', S.settings.maxRounds, (v) => { S.settings.maxRounds = v; }, 1, 100),
    num('Goal rounds', S.settings.goalRounds, (v) => { S.settings.goalRounds = v; }, 1, 50),
    h('div', { class: 'group' }, 'ChatGPT'),
    sw('Temporary chats', 'New conversations open as Temporary Chat (not saved to ChatGPT history)', () => S.settings.temporaryChats, (v) => { S.settings.temporaryChats = v; }),
    h('div', { class: 'group' }, 'Appearance'),
    h('div', { class: 'seg' }, [['dark', 'Dark'], ['light', 'Light']].map(([k, l]) => h('button', { class: S.settings.theme === k ? 'sel' : '', onclick: () => { S.settings.theme = k; save(); render(); settingsSheet(); } }, l))),
    h('div', { class: 'group' }, 'More'),
    h('button', { class: 'opt', onclick: notifySheet }, h('span', { class: 't' }, 'Phone notifications', h('small', {}, 'Android, ntfy, Telegram'))),
    h('button', { class: 'opt', onclick: aboutSheet }, h('span', { class: 't' }, 'About & licenses')),
  ]);
}
function notifySheet() {
  const p = S.settings.push;
  const topic = h('input', { value: p.ntfyTopic, placeholder: 'a-long-random-topic-name' });
  const server = h('input', { value: p.ntfyServer });
  const token = h('input', { type: 'password', placeholder: Native.hasTelegramToken() ? 'Saved — paste to replace' : '123456:ABC…' });
  const linkInfo = h('div', { class: 'small-dim' }, p.telegramChat ? 'Linked to your bot.' : 'Not linked.');
  const sw = (label, sub, key) => h('div', { class: 'switch' }, h('span', { class: 't' }, label, h('small', {}, sub)), h('input', { type: 'checkbox', checked: !!p[key], onchange: (e) => { p[key] = e.target.checked; save(); } }));
  openSheet('Phone notifications', [
    h('div', { class: 'small-dim' }, 'Get a message when a chat finishes, needs you or fails.'),
    sw('Android notifications', 'On this phone', 'local'),
    sw('Include chat names and answers', 'Off: messages only say that something happened', 'includeContent'),
    h('div', { class: 'group' }, 'ntfy'),
    sw('Send to ntfy', 'Free app; anyone who knows the topic can read it', 'ntfy'),
    h('label', { class: 'field' }, 'Topic', topic), h('label', { class: 'field' }, 'Server', server),
    h('button', { class: 'secondary', onclick: async () => { p.ntfyTopic = topic.value.trim(); p.ntfyServer = server.value.trim(); save(); const r = await nativeAsync('ntfy', p.ntfyServer, p.ntfyTopic, 'Chat Fusion', 'Test notification'); toast(r.ok ? 'Sent' : r.error); } }, 'Save & test'),
    h('div', { class: 'group' }, 'Telegram (your own bot)'),
    sw('Send to Telegram', 'Also answers /status, /stop and /deny. Nothing can be allowed remotely.', 'telegram'),
    h('label', { class: 'field' }, 'Bot token from @BotFather', token),
    linkInfo,
    h('button', { class: 'secondary', style: 'margin-top:8px', onclick: () => linkTelegram(token.value.trim(), linkInfo) }, 'Link bot'),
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
function aboutSheet() {
  const pf = J(Native.platform());
  openSheet('About', [
    h('p', {}, 'Chat Fusion merges two MIT-licensed desktop apps into one Android app:'),
    h('p', { class: 'small-dim' }, '• Chat On Steroids — workspace, tools, workers, task plans, steps for you, phone notifications, projects.\n• Codex ChatGPT Web — web model catalog, Browser-only / Full harness / Zero Risk modes, temporary chats, five-tab cap, smoke test.'),
    h('p', { class: 'small-dim' }, 'Independent and unofficial. Not affiliated with or endorsed by OpenAI. ChatGPT and Codex are OpenAI trademarks. It automates the ChatGPT web page you are signed in to, which is not a public API: use it within OpenAI\'s terms and your plan\'s limits.'),
    h('p', { class: 'small-dim' }, 'Device: ' + (pf.device || '?') + ' · Android ' + (pf.android || '?') + ' · ' + (pf.abi || '')),
  ]);
}

// ---------------------------------------------------------------- command dock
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

// ---------------------------------------------------------------- composer
function onSend() {
  const inp = $('#input');
  const text = inp.value.trim();
  let c = current();
  if (!text) { if (c && (c.status === 'running' || c.status === 'queued')) stopChat(c); return; }
  if (!c) { c = newChat(); S.current = c.id; }
  inp.value = ''; autosize();
  if (c.mode === 'zero' && c.status === 'waiting') return zeroRiskReply(c, text);
  if (c.status === 'running' || c.status === 'queued') {
    rtOf(c).steer.push(text);
    push(c, { kind: 'note', text: 'Correction queued — it goes with the next message to ChatGPT: “' + clipText(text, 80) + '”' });
    return;
  }
  const full = c.checkpoint ? 'Checkpoint from the previous chat:\n' + c.checkpoint + '\n\n' + text : text;
  c.checkpoint = null;
  startTurn(c, full);
  render();
}
function autosize() { const t = $('#input'); t.style.height = 'auto'; t.style.height = Math.min(140, t.scrollHeight) + 'px'; render(); }

$('#btnSend').addEventListener('click', onSend);
$('#input').addEventListener('input', autosize);
$('#btnMenu').addEventListener('click', () => toggleDrawer(true));
$('#scrim').addEventListener('click', () => { closeSheet(); toggleDrawer(false); });
$('#sheetClose').addEventListener('click', closeSheet);
$('#btnModel').addEventListener('click', modelSheet);
$('#btnMode').addEventListener('click', modeSheet);
$('#btnWorkers').addEventListener('click', workersSheet);
$('#btnFiles').addEventListener('click', () => filesSheet());
$('#btnMore').addEventListener('click', () => { const c = current(); if (c) chatMenu(c); else toast('Start a chat first'); });
$('#btnNewChat').addEventListener('click', () => { const c = newChat({ projectId: ui.project || undefined }); openChat(c.id); });
$('#btnNewProject').addEventListener('click', () => projectSheet());
$('#btnSetup').addEventListener('click', () => { toggleDrawer(false); setupSheet(); });
$('#btnSettings').addEventListener('click', () => { toggleDrawer(false); settingsSheet(); });
$('#btnChatGPT').addEventListener('click', () => { toggleDrawer(false); page.show('setup', 'ChatGPT'); });
$('#chatSearch').addEventListener('input', (e) => { ui.search = e.target.value; renderDrawer(); });
$('#dockClose').addEventListener('click', () => $('#dock').classList.add('hidden'));
$('#dockStop').addEventListener('click', () => { if (dockId) Native.stopExec(dockId); });

// Chats that were running when the app closed cannot resume their wait; mark them.
for (const c of S.chats) if (c.status === 'running' || c.status === 'queued') { c.status = 'idle'; c.items.push({ id: uid(), kind: 'note', t: Date.now(), text: 'The app was closed while this chat was working. Open its ChatGPT page to see the reply.' }); }
if (!S.setup.signedIn && !S.chats.length) setTimeout(setupSheet, 400);
render();
window.FusionApp = { S, render, openChat, newChat, push, modelSheet, modeSheet, settingsSheet, setupSheet, workersSheet, filesSheet, notifySheet, chatMenu, startTurn, rtOf };
