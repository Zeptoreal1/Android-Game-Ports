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
  const reply = (cb, obj) => setTimeout(() => window.Fusion.reply(cb, typeof obj === 'string' ? obj : JSON.stringify(obj)), 60);
  const sim = {}; // per page id

  function script(text) {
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
      lastComplete: !p.busy, last: last == null ? null : { text: last, code }, send: { status: 'sent' }, modelResult: { status: 'selected', effort: 'High' } };
  }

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
        setTimeout(() => { p.msgs.push(''); p.target = script(text); p.shown = ''; p.busy = true; }, 700);
        r = { ok: true, baseline };
      } else if (fn === 'smoke') r = { ok: true, signedIn: true, composer: true, sendButton: true, modelPicker: true };
      else r = { ok: true };
      reply(cb, r);
    },
    pageLoad() {}, pageShow() { alert('On the phone this opens the live ChatGPT page.'); }, pageClose() {}, pageLimit: () => 5,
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
  };
})();
