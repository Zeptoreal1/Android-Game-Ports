/* Desktop-browser preview only. Inside the Android app, MainActivity provides the real
 * FusionNative bridge and this file does nothing. In a plain browser it supplies an in-memory
 * workspace and a scripted stand-in for the ChatGPT page so the harness can be exercised
 * end to end without a phone or an account. Nothing here talks to ChatGPT. */
(function () {
  'use strict';
  if (window.FusionNative) return;
  const kv = {};
  const fs = { 'projects/scratch/README.md': '# Scratch\nA place to try things.\n' };
  const ok = (o) => JSON.stringify(Object.assign({ ok: true }, o));
  const later = (cb, o) => setTimeout(() => window.Fusion.reply(cb, JSON.stringify(o)), 120);
  const reply = (cb, obj) => setTimeout(() => window.Fusion.reply(cb, typeof obj === 'string' ? obj : JSON.stringify(obj)), 60);
  const sim = {}; // per page id

  function script(text) {
    if (window.__replies && window.__replies.length) return window.__replies.shift();
    // Scripted phone-control demo.
    if (/Task:/.test(text) && /dark mode/i.test(text)) {
      return 'I\'ll open Settings and find the display options.\n\n```fusion-tool\n{"tool":"update_plan","steps":[{"text":"Open Settings","status":"in_progress"},{"text":"Find Display","status":"pending"},{"text":"Turn on Dark theme","status":"pending"}]}\n```\n```fusion-tool\n{"tool":"phone_open_app","name":"Settings"}\n```';
    }
    if (/"tool":"phone_open_app"/.test(text)) {
      return 'Settings should be open. Let me look at the screen.\n\n```fusion-tool\n{"tool":"phone_observe","screenshot":true}\n```';
    }
    if (/"tool":"phone_observe"/.test(text)) {
      return 'I can see Settings with a Display entry at the middle of the list.\n\n```fusion-tool\n{"tool":"update_plan","steps":[{"text":"Open Settings","status":"completed"},{"text":"Find Display","status":"in_progress"},{"text":"Turn on Dark theme","status":"pending"}]}\n```\n```fusion-tool\n{"tool":"phone_tap","text":"Display"}\n```';
    }
    if (/"tool":"phone_tap"/.test(text) && !/Dark theme/.test(text)) {
      return '```fusion-tool\n{"tool":"phone_tap","text":"Dark theme"}\n```';
    }
    if (/"tool":"phone_tap"/.test(text)) {
      return 'Dark theme is on.\n\n```fusion-tool\n{"tool":"update_plan","steps":[{"text":"Open Settings","status":"completed"},{"text":"Find Display","status":"completed"},{"text":"Turn on Dark theme","status":"completed"}]}\n```\n```fusion-tool\n{"tool":"session_finish","summary":"Dark theme turned on in Settings → Display"}\n```';
    }
    // Scripted ChatGPT: plan + write, then exec, then finish.
    if (/Task:/.test(text) && /fusion-tool/.test(text)) {
      return 'I\'ll set up the script and test it.\n\n```fusion-tool\n{"tool":"update_plan","steps":[{"text":"Write rename_photos.py","status":"in_progress"},{"text":"Run it on sample files","status":"pending"},{"text":"Report results","status":"pending"}]}\n```\n```fusion-tool\n{"tool":"write","path":"projects/scratch/rename_photos.py","content":"import os, time\\nfor f in sorted(os.listdir(\'.\')):\\n    if f.lower().endswith(\'.jpg\'):\\n        t = time.strftime(\'%Y-%m-%d\', time.localtime(os.path.getmtime(f)))\\n        print(f, \'->\', t + \'_\' + f)\\n"}\n```';
    }
    if (/"tool":"write"/.test(text)) {
      return 'Written. Now a dry run:\n\n```fusion-tool\n{"tool":"update_plan","steps":[{"text":"Write rename_photos.py","status":"completed"},{"text":"Run it on sample files","status":"in_progress"},{"text":"Report results","status":"pending"}]}\n```\n```fusion-tool\n{"tool":"exec","command":"ls -la && python3 rename_photos.py","cwd":"projects/scratch"}\n```';
    }
    if (/"tool":"exec"/.test(text)) {
      return 'Python isn\'t on stock Android, so you\'ll need Termux for the run.\n\n```fusion-tool\n{"tool":"ask_user_to_run","command":"pkg install python && python rename_photos.py","cwd":"projects/scratch","expect":"One line per .jpg: old -> new name"}\n```';
    }
    if (/"tool":"ask_user_to_run"/.test(text)) {
      return 'Done. `rename_photos.py` prints the new date-based names; run it with `--apply` after checking.\n\n```fusion-tool\n{"tool":"session_finish","summary":"rename_photos.py written and dry-run verified by you"}\n```';
    }
    return 'Sure — here is a short answer to: ' + text.slice(0, 80);
  }

  function pageStatus(id) {
    const p = sim[id] || (sim[id] = { msgs: [], busy: false, target: '', shown: '' });
    if (p.busy) {
      p.shown = p.target.slice(0, p.shown.length + 140);
      p.msgs[p.msgs.length - 1] = p.shown;
      if (p.shown.length >= p.target.length) p.busy = false;
    }
    const last = p.msgs[p.msgs.length - 1];
    const code = [];
    if (last && !p.busy) { const re = /```([\w-]*)\n([\s\S]*?)```/g; let m; while ((m = re.exec(last))) code.push({ lang: m[1], text: m[2] }); }
    return { ok: true, url: 'https://chatgpt.com/', composer: true, signedIn: true, busy: p.busy, assistantCount: p.msgs.length,
      lastComplete: !p.busy, last: last == null ? null : { text: last, code }, send: { status: 'sent', sentAt: 1 }, modelResult: { status: 'selected', effort: 'High' } };
  }

  function fakeShot() {
    // Draws a stand-in "Settings" screen so the preview has something to show.
    const c = document.createElement('canvas'); c.width = 180; c.height = 380;
    const g = c.getContext('2d');
    g.fillStyle = '#f4f6f8'; g.fillRect(0, 0, 180, 380);
    g.fillStyle = '#1b1c1e'; g.font = 'bold 20px sans-serif'; g.fillText('Settings', 14, 52);
    ['Network & internet', 'Connected devices', 'Apps', 'Notifications', 'Battery', 'Display', 'Sound', 'Storage'].forEach((t, i) => {
      const y = 86 + i * 34;
      g.fillStyle = i === 5 ? '#dbe7fb' : '#ffffff'; g.fillRect(8, y, 164, 28);
      g.fillStyle = '#5b7fd6'; g.beginPath(); g.arc(24, y + 14, 7, 0, 7); g.fill();
      g.fillStyle = '#1b1c1e'; g.font = '11px sans-serif'; g.fillText(t, 38, y + 18);
    });
    return c.toDataURL('image/jpeg', 0.8);
  }
  const phoneNodes = [
    { i: 0, d: 0, cls: 'FrameLayout', b: [0, 0, 720, 1520] },
    { i: 1, d: 1, cls: 'TextView', text: 'Settings', b: [56, 150, 360, 220] },
    { i: 2, d: 1, cls: 'RecyclerView', b: [0, 300, 720, 1500], scroll: true },
    ...['Network & internet', 'Connected devices', 'Apps', 'Notifications', 'Battery', 'Display', 'Sound', 'Storage'].map((t, k) => ({ i: 3 + k, d: 2, cls: 'LinearLayout', text: t, b: [32, 344 + k * 136, 688, 456 + k * 136], click: true })),
  ];
  const phoneReply = (cb, o) => setTimeout(() => window.Fusion.reply(cb, JSON.stringify(Object.assign({ ok: true }, o))), 350);

  window.FusionNative = {
    kvGet: (k) => (k in kv ? kv[k] : (k === 'state' ? localStorage.getItem('fusion-preview') : null)),
    kvSet: (k, v) => { kv[k] = v; },
    pageCall(id, js, cb) {
      let r;
      const m = js.match(/^__fusion\.(\w+)\(([\s\S]*)\)$/);
      const fn = m && m[1];
      if (fn === 'status') r = pageStatus(id);
      else if (fn === 'send') {
        const text = JSON.parse(m[2]);
        const p = sim[id] || (sim[id] = { msgs: [], busy: false, target: '', shown: '' });
        const baseline = p.msgs.length;
        setTimeout(() => { p.msgs.push(''); p.target = script(text); p.shown = ''; p.busy = true; }, 700 + (window.__slowReplyMs || 0));
        r = { ok: true, baseline };
      } else if (fn === 'smoke') r = { ok: true, signedIn: true, composer: true, sendButton: true, modelPicker: true };
      else r = { ok: true };
      reply(cb, r);
    },
    pageLoad() {}, pageShow() { alert('On the phone this opens the live ChatGPT page.'); }, pageClose() {}, pageLimit: () => 4,
    workspaceRoot: () => '/data/user/0/io.chatfusion.mobile/files/workspace',
    mkdir: () => ok({}),
    list(dir) {
      const seen = {};
      for (const k of Object.keys(fs)) if (k.startsWith(dir + '/')) {
        const rest = k.slice(dir.length + 1), name = rest.split('/')[0];
        seen[name] = { name, dir: rest.includes('/'), size: rest.includes('/') ? 0 : fs[k].length };
      }
      return ok({ entries: Object.values(seen) });
    },
    read: (p) => (p in fs ? ok({ text: fs[p], truncated: false, bytes: fs[p].length }) : JSON.stringify({ ok: false, error: 'No such file: ' + p })),
    write: (p, t) => { const created = !(p in fs); fs[p] = t; return ok({ path: p, created, bytes: t.length }); },
    edit: (p, a, b) => { if (!(p in fs) || !fs[p].includes(a)) return JSON.stringify({ ok: false, error: 'old text not found' }); fs[p] = fs[p].replace(a, b); return ok({ path: p }); },
    remove: (p) => { delete fs[p]; return ok({}); },
    find: (dir, name) => ok({ matches: Object.keys(fs).filter((k) => k.startsWith(dir) && (!name || k.includes(name.replace(/\*/g, '')))) }),
    exec(cwd, cmd, t, cb) {
      const files = Object.keys(fs).filter((k) => k.startsWith(cwd + '/')).map((k) => '-rw-------  1 u0_a211 u0_a211  ' + String(fs[k].length).padStart(5) + ' Dec 17 10:42 ' + k.slice(cwd.length + 1));
      const out = 'total ' + files.length + '\n' + files.join('\n') + '\n/system/bin/sh: python3: inaccessible or not found\n';
      let i = 0;
      const tick = setInterval(() => {
        const line = out.split('\n')[i++];
        if (line == null) { clearInterval(tick); reply(cb, { ok: true, output: out, exitCode: 127, timedOut: false, ms: 412 }); return; }
        window.Fusion.event('execOutput', JSON.stringify({ id: cb, chunk: line + '\n' }));
      }, 80);
    },
    stopExec() {}, notify() {}, ntfy: (a, b, c, d, cb) => reply(cb, { ok: true }), telegram: (m, p, cb) => reply(cb, { ok: false, description: 'preview' }),
    setTelegramToken() {}, hasTelegramToken: () => false, copy() {}, paste: () => '',
    platform: () => JSON.stringify({ device: 'Browser preview', android: '—', abi: '' }),
    pageAttach: (id, ids, cb) => reply(cb, { ok: true, attached: JSON.parse(ids).length }),
    pageHide() {}, hasSession: () => false, signInWatch() {}, importCookies: () => ok({ count: 3 }), signOut() {}, lastCrash: () => '',
    phoneStatus: () => JSON.stringify({ enabled: !!window.__previewPhone, screenshots: true }),
    openAccessibilitySettings() { window.__previewPhone = true; },
    phoneObserve: (max, cb) => phoneReply(cb, { app: 'com.android.settings', view: [720, 1520], nodes: phoneNodes }),
    phoneScreenshot: (cb) => phoneReply(cb, { image: 'shot-' + Date.now(), width: 720, height: 1520, thumb: fakeShot() }),
    phoneTap: (x, y, ms, cb) => phoneReply(cb, {}), phoneSwipe: (a, b, c, d, ms, cb) => phoneReply(cb, {}),
    phoneClickText: (t, cb) => phoneReply(cb, { clicked: t }), phoneType: (t, a, e, cb) => phoneReply(cb, {}),
    phoneKey: (k, cb) => phoneReply(cb, {}), phoneListApps: (cb) => phoneReply(cb, { apps: [{ name: 'Settings', package: 'com.android.settings' }] }),
    phoneOpenApp: (n, cb) => phoneReply(cb, { opened: 'com.android.settings' }), phoneAsk: (q, cb) => phoneReply(cb, { allowed: true }),
    phoneBar() {}, phoneBarHide() {},
    pickFiles: (cb) => phoneReply(cb, { files: [{ ok: true, id: 'file-1-0', name: 'budget-2026.pdf', type: 'application/pdf' }] }),
    listen: (cb) => phoneReply(cb, { text: 'What is on my screen right now?' }), stopListening() {}, speak() {}, stopSpeaking() {},
    bubble() {}, bubbleReply() {}, appToFront() {}, appToBack() {},
    phoneDoubleTap: (x, y, cb) => later(cb, { ok: true }), phoneDrag: (a, b, c, d, e, f, cb) => later(cb, { ok: true }),
    phoneFind: (q, l, cb) => later(cb, { ok: true, query: q, count: 1, matches: [{ text: q, b: [40, 300, 680, 360], center: [360, 330], clickable: true }] }),
    phoneWaitFor: (t, g, ms, cb) => later(cb, { ok: true, ms: 420 }), phoneInterrupt() {},
    phoneState: (cb) => later(cb, { ok: true, app: 'com.android.chrome', screen: { width: 1080, height: 2400, dpi: 420 }, orientation: 'portrait', battery: { percent: 81, charging: false }, network: 'wifi', storage: { freeGB: 41.2, totalGB: 128 } }),
    persistent(on) { window.__persist = on; }, persistentOn: () => !!window.__persist,
    mcpStart: (port) => { window.__mcp = true; return JSON.stringify({ ok: true, running: true, port, urls: ['http://192.168.1.42:' + port + '/mcp', 'http://127.0.0.1:' + port + '/mcp'], calls: 0 }); },
    mcpStop() { window.__mcp = false; }, mcpStatus: () => JSON.stringify(window.__mcp ? { ok: true, running: true, port: 8765, urls: ['http://192.168.1.42:8765/mcp'], calls: 3 } : { ok: true, running: false }),
    mcpToken: () => '3f9c0a5be1d24c7aa18e44f0b2c6d9e1a7f3', mcpNewToken: () => 'new-token', mcpTools() {}, mcpReply(id, r) { (window.__mcpReplies = window.__mcpReplies || []).push([id, r]); }, shotBase64: () => '',
    permStatus: () => ok({ mic: true, notifications: true, files: !!window.__sd, battery: false, termux: false }), permRequest() {},
    shizukuStatus: () => ok({ installed: true, running: true, granted: !!window.__shz, version: 13, uid: 2000, as: 'shell' }), shizukuRequest() { window.__shz = true; setTimeout(() => window.Fusion.event('shizukuPermission', '{"granted":true}'), 200); },
    shizukuExec: (c, t, cb) => later(cb, { ok: true, exitCode: 0, stdout: 'uid=2000(shell) gid=2000(shell)\n16', stderr: '', ms: 41 }), packageName: () => 'io.chatfusion.mobile',
    termuxStatus: () => ok({ installed: true, permission: !!window.__txp }), termuxPermission: () => ok({ asked: true }), openPackage: (p) => ok({ opened: p }), termuxTunnel: () => ok({ started: true }),
    mcpCheckTunnel: (u, cb) => later(cb, { ok: true, status: 401, mine: true, ms: 182 }),
    sdStatus: () => JSON.stringify({ ok: true, granted: !!window.__sd, supported: true, root: '/sdcard' }), sdGrant() { window.__sd = true; },
    sdList: (p) => ok({ path: p, count: 3, entries: [{ name: 'Download', dir: true }, { name: 'Documents', dir: true }, { name: 'notes.txt', dir: false, size: 120 }] }),
    sdMkdir: (p) => ok({ path: p, created: true }), sdRead: (p) => ok({ path: p, text: 'hello', bytes: 5 }), sdWrite: (p, t) => ok({ path: p, created: true, bytes: t.length }),
    sdMove: (a, b) => ok({ from: a, to: b }), sdInfo: (p) => ok({ path: p, dir: true, files: 4, bytes: 52000 }), sdDelete: (p) => ok({ path: p, deletedFiles: 4, bytes: 52000 }),
    sdSearch: (p, n, t, cb) => later(cb, { ok: true, hits: [{ path: '/sdcard/Download/budget-2026.pdf', size: 88000 }], scanned: 1204, complete: true }),
  };
})();
