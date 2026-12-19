'use strict';
/* Chat Fusion — AI Tool Builder, themes, phone files, persistent check-ins and the MCP bridge.
 * Loaded after app.js and uses its globals (S, h, ic, runTool, approve, …).
 *
 * A custom tool is either a WORKFLOW (a list of existing tool calls with {{templates}}) or a
 * SCRIPT (JavaScript run in a Web Worker made from a blob). The worker inherits the page's
 * Content-Security-Policy: connect-src 'none' blocks fetch/XHR/WebSocket, script-src 'self'
 * blocks eval and importScripts, and it has no access to the native bridge. The only way out is
 * call(tool, args), which the app checks against the tool's declared permissions and then runs
 * through runTool — the same permission settings and approvals as any ChatGPT tool call.
 * A custom tool can never call tool_* management tools, change settings or widen permissions. */

const TB_MGMT = ['tool_create', 'tool_edit', 'tool_test', 'tool_validate', 'tool_register', 'tool_execute', 'tool_list', 'tool_inspect',
  'tool_enable', 'tool_disable', 'tool_delete', 'tool_rollback', 'tool_export', 'tool_import', 'tool_logs'];
const TB_NEVER = new Set([...TB_MGMT, 'update_plan', 'session_finish', 'agents', 'theme_set', 'theme_reset']);
const TB_READONLY = new Set(['read', 'list', 'find', 'phone_observe', 'phone_find', 'phone_state', 'phone_wait_for', 'phone_list_apps', 'phone_wait', 'theme_get']);
const TB_NAME = /^[a-z][a-z0-9_]{2,39}$/;
const TB_LIMITS = { timeoutMs: 20000, maxTimeoutMs: 60000, maxCalls: 40, maxOutput: 20000, maxLogs: 60, maxVersions: 20, maxDepth: 3, maxSteps: 30, maxCode: 30000 };
const tbRunning = new Set();

function tbAll() { return S.settings.customTools || (S.settings.customTools = []); }
function tbGet(name) { return tbAll().find((t) => t.name === String(name || '')); }
function tbLive() { return tbAll().filter((t) => t.enabled && t.status === 'registered'); }
function builtinNames() {
  const saved = S.settings.customTools; S.settings.customTools = [];
  try { return new Set(toolList({ parent: null, projectId: 'scratch' }).map((x) => x.split(' ')[0]).concat(TB_MGMT, BUILTIN_EXTRA)); }
  finally { S.settings.customTools = saved; }
}
const BUILTIN_EXTRA = ['shizuku_exec', 'read', 'list', 'find', 'write', 'edit', 'exec', 'ask_user_to_run', 'update_plan', 'agents', 'session_finish', 'phone_observe', 'phone_list_apps',
  'phone_tap', 'phone_long_press', 'phone_swipe', 'phone_type', 'phone_key', 'phone_open_app', 'phone_wait', 'phone_double_tap', 'phone_drag', 'phone_sequence',
  'phone_find', 'phone_wait_for', 'phone_state', 'phone_files', 'theme_set', 'theme_get', 'theme_reset'];
function tbLog(name, entry) {
  const logs = S.toolLogs || (S.toolLogs = {});
  const l = logs[name] || (logs[name] = []);
  l.unshift(Object.assign({ t: Date.now() }, entry));
  l.length = Math.min(l.length, TB_LIMITS.maxLogs);
  save();
}

// ---- definition, schemas, validation
function tbNormalize(def, prev) {
  const t = prev ? JSON.parse(JSON.stringify(prev)) : { versions: [], enabled: false, version: 0 };
  if (def.name != null) t.name = String(def.name).trim();
  if (def.description != null) t.description = String(def.description).slice(0, 600);
  const schema = def.input_schema || def.inputSchema;
  if (schema) t.input = schema;
  else if (def.params && !t.input) t.input = { type: 'object', properties: Object.fromEntries([].concat(def.params).map((p) => [String(p), { type: 'string' }])), required: [].concat(def.params).map(String) };
  if (!t.input) t.input = { type: 'object', properties: {}, required: [] };
  const out = def.output_schema || def.outputSchema;
  if (out) t.output = out; else if (!t.output) t.output = { type: 'object', description: 'Tool result' };
  if (def.steps) { t.kind = 'workflow'; t.impl = def.steps; }
  if (def.code) { t.kind = 'script'; t.impl = String(def.code); }
  if (def.permissions || def.perms) t.perms = [].concat(def.permissions || def.perms).map(String);
  if (!t.perms) t.perms = t.kind === 'workflow' && Array.isArray(t.impl) ? [...new Set(t.impl.map((s) => s && s.tool).filter(Boolean))] : [];
  if (def.timeout_ms) t.timeoutMs = Math.min(TB_LIMITS.maxTimeoutMs, Math.max(500, def.timeout_ms | 0));
  if (def.approve_each_run != null) t.approveEachRun = !!def.approve_each_run;
  t.version = (t.version || 0) + 1;
  t.status = 'draft'; t.enabled = false; t.validation = null; t.test = null; t.updated = Date.now();
  t.note = String(def.note || (prev ? 'edited' : 'created'));
  return t;
}
function snapshot(t) {
  const { versions, ...rest } = t;
  return JSON.parse(JSON.stringify(rest));
}
async function tbValidate(t) {
  const errors = [], warnings = [];
  const builtin = builtinNames();
  if (!TB_NAME.test(t.name || '')) errors.push('name must be 3–40 chars: lowercase letters, digits, _ and start with a letter');
  if (builtin.has(t.name)) errors.push('name collides with a built-in tool');
  if (tbAll().filter((x) => x.name === t.name).length > 1) errors.push('name is not unique');
  if (!t.description || t.description.length < 8) errors.push('description is required (say what it does)');
  const s = t.input;
  if (!s || s.type !== 'object' || typeof s.properties !== 'object') errors.push('input_schema must be {"type":"object","properties":{…},"required":[…]}');
  else {
    for (const [k, v] of Object.entries(s.properties)) if (!v || !['string', 'number', 'integer', 'boolean', 'array', 'object'].includes(v.type)) errors.push('input property "' + k + '" needs a JSON-schema type');
    for (const r of s.required || []) if (!(r in s.properties)) errors.push('required "' + r + '" is not a property');
  }
  if (!t.output || typeof t.output !== 'object') errors.push('output_schema must be a JSON-schema object');
  for (const p of t.perms || []) {
    if (TB_NEVER.has(p)) errors.push('permission "' + p + '" can never be granted to a custom tool');
    else if (!builtin.has(p) && !tbGet(p)) errors.push('permission "' + p + '" is not a known tool');
    if (p === t.name) errors.push('a tool cannot call itself');
  }
  if (t.kind === 'workflow') {
    if (!Array.isArray(t.impl) || !t.impl.length) errors.push('steps must be a non-empty array');
    else {
      if (t.impl.length > TB_LIMITS.maxSteps) errors.push('at most ' + TB_LIMITS.maxSteps + ' steps');
      t.impl.forEach((st, i) => {
        if (!st || typeof st.tool !== 'string') errors.push('step ' + i + ' needs a "tool"');
        else if (!(t.perms || []).includes(st.tool)) errors.push('step ' + i + ' calls "' + st.tool + '" which is not in permissions');
        const refs = JSON.stringify(st).match(/\{\{\s*([^}]+?)\s*\}\}/g) || [];
        for (const r of refs) {
          const k = r.replace(/[{}\s]/g, '');
          const root = k.split('.')[0];
          if (root === 'steps') { const n = +k.split('.')[1]; if (!(n < i)) errors.push('step ' + i + ' refers to ' + k + ' before it has run'); }
          else if (root !== 'prev' && root !== 'args' && !(s && s.properties && root in s.properties)) errors.push('step ' + i + ' uses unknown {{' + k + '}}');
        }
      });
    }
  } else if (t.kind === 'script') {
    if (typeof t.impl !== 'string' || !t.impl.trim()) errors.push('code is empty');
    else if (t.impl.length > TB_LIMITS.maxCode) errors.push('code is longer than ' + TB_LIMITS.maxCode + ' chars');
    else {
      const syntax = await workerSyntax(t.impl);
      if (syntax) errors.push('code does not compile: ' + syntax);
      for (const m of t.impl.matchAll(/call\(\s*['"]([a-z0-9_]+)['"]/g)) if (!(t.perms || []).includes(m[1])) errors.push('code calls "' + m[1] + '" which is not in permissions');
      if (!/return\b/.test(t.impl)) warnings.push('code never returns a value');
    }
  } else errors.push('give either steps (workflow) or code (script)');
  return { ok: !errors.length, errors, warnings, version: t.version, t: Date.now() };
}

// ---- sandbox
function workerSource(code) {
  return '"use strict";\n' +
    'const __pending = new Map(); let __n = 0, __calls = 0;\n' +
    'const call = (tool, args) => new Promise((res) => { const id = ++__n; __pending.set(id, res); postMessage({ type: "call", id, tool: String(tool), args: args || {} }); });\n' +
    'const log = (...a) => postMessage({ type: "log", text: a.map((x) => typeof x === "string" ? x : JSON.stringify(x)).join(" ").slice(0, 800) });\n' +
    'const sleep = (ms) => new Promise((r) => setTimeout(r, Math.min(10000, ms | 0)));\n' +
    'const __run = async (args) => {\n' + code + '\n};\n' +
    'onmessage = async (e) => { const m = e.data;\n' +
    '  if (m.type === "result") { const r = __pending.get(m.id); __pending.delete(m.id); if (r) r(m.value); return; }\n' +
    '  if (m.type === "run") { try { const out = await __run(m.args); postMessage({ type: "done", out: out === undefined ? null : out }); }\n' +
    '    catch (err) { postMessage({ type: "done", error: String(err && err.message || err) }); } } };\n' +
    'postMessage({ type: "ready" });\n';
}
// Blob workers can be refused for file:// pages in some WebViews; a data: URL worker is the fallback.
function makeWorker(src) {
  try { return new Worker(URL.createObjectURL(new Blob([src], { type: 'text/javascript' }))); }
  catch (e) { return new Worker('data:text/javascript;charset=utf-8,' + encodeURIComponent(src)); }
}
function workerSyntax(code) {
  return new Promise((resolve) => {
    let w;
    try { w = makeWorker(workerSource(code)); }
    catch (e) { resolve('sandbox unavailable: ' + e.message); return; }
    const end = (v) => { clearTimeout(timer); w.terminate(); resolve(v); };
    const timer = setTimeout(() => end(null), 3000);
    w.onmessage = (e) => { if (e.data.type === 'ready') end(null); };
    w.onerror = (e) => { e.preventDefault(); end(String(e.message || 'syntax error').replace(/^Uncaught /, '')); };
  });
}
function runScript(t, args, inner, logs) {
  return new Promise((resolve) => {
    let w, calls = 0;
    try { w = makeWorker(workerSource(t.impl)); }
    catch (e) { resolve({ ok: false, error: 'Sandbox unavailable: ' + e.message }); return; }
    const handle = { stop: () => end({ ok: false, error: 'Stopped' }) };
    tbRunning.add(handle);
    const end = (v) => { clearTimeout(timer); w.terminate(); tbRunning.delete(handle); resolve(v); };
    const timer = setTimeout(() => end({ ok: false, error: 'Timed out after ' + (t.timeoutMs || TB_LIMITS.timeoutMs) + ' ms' }), t.timeoutMs || TB_LIMITS.timeoutMs);
    w.onerror = (e) => { e.preventDefault(); end({ ok: false, error: String(e.message || 'script error') }); };
    w.onmessage = async (e) => {
      const m = e.data;
      if (m.type === 'ready') w.postMessage({ type: 'run', args });
      else if (m.type === 'log') { if (logs.length < 50) logs.push(m.text); }
      else if (m.type === 'call') {
        if (++calls > TB_LIMITS.maxCalls) { end({ ok: false, error: 'More than ' + TB_LIMITS.maxCalls + ' tool calls' }); return; }
        let value;
        try { value = await inner(m.tool, m.args); } catch (err) { value = { ok: false, error: String(err.message || err) }; }
        w.postMessage({ type: 'result', id: m.id, value: JSON.parse(JSON.stringify(value == null ? null : value)) });
      } else if (m.type === 'done') {
        if (m.error) end({ ok: false, error: m.error });
        else {
          const text = JSON.stringify(m.out);
          end(text && text.length > TB_LIMITS.maxOutput ? { ok: true, output: text.slice(0, TB_LIMITS.maxOutput), truncated: true } : { ok: true, output: m.out });
        }
      }
    };
  });
}
function fillTemplate(v, ctx) {
  if (typeof v === 'string') {
    const whole = v.match(/^\{\{\s*([^}]+?)\s*\}\}$/);
    if (whole) return lookup(ctx, whole[1]);
    return v.replace(/\{\{\s*([^}]+?)\s*\}\}/g, (_, k) => { const x = lookup(ctx, k); return x == null ? '' : typeof x === 'object' ? JSON.stringify(x) : String(x); });
  }
  if (Array.isArray(v)) return v.map((x) => fillTemplate(x, ctx));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, fillTemplate(x, ctx)]));
  return v;
}
function lookup(ctx, path) {
  const parts = path.split('.');
  let cur = parts[0] in ctx ? ctx : ctx.args;
  for (const p of parts) { if (cur == null) return undefined; cur = cur[p]; }
  return cur;
}
function checkArgs(t, args) {
  const s = t.input || {}, errs = [];
  for (const r of s.required || []) if (args[r] == null || args[r] === '') errs.push('missing "' + r + '"');
  for (const [k, v] of Object.entries(args)) {
    const d = (s.properties || {})[k];
    if (!d) continue;
    const ty = Array.isArray(v) ? 'array' : v === null ? 'null' : typeof v;
    if (d.type === 'integer' ? !Number.isInteger(v) : d.type !== ty) errs.push('"' + k + '" should be ' + d.type);
  }
  return errs;
}

/** Runs a custom tool. mode: 'run' | 'test'. Inner calls go through runTool (permissions + approvals). */
async function tbExecute(chat, t, args, mode, depth) {
  args = args && typeof args === 'object' ? args : {};
  const started = Date.now(), logs = [], trace = [];
  const bad = checkArgs(t, args);
  if (bad.length) return { ok: false, error: 'Bad arguments: ' + bad.join('; ') };
  const inner = async (tool, a) => {
    if (TB_NEVER.has(tool)) return { ok: false, error: tool + ' can never be called from a custom tool' };
    if (!(t.perms || []).includes(tool)) return { ok: false, error: 'Not permitted: "' + tool + '" is not in this tool\'s permissions' };
    if (rtOf(chat).abort) return { ok: false, error: 'Stopped' };
    const call = Object.assign({}, a || {}, { tool });
    let r;
    const sub = tbGet(tool);
    if (sub) {
      if ((depth || 0) + 1 > TB_LIMITS.maxDepth) r = { ok: false, error: 'Custom tools nest too deep' };
      else if (!(sub.enabled && sub.status === 'registered')) r = { ok: false, error: tool + ' is not enabled' };
      else r = await tbExecute(chat, sub, a, mode, (depth || 0) + 1);
    } else {
      if (mode === 'test' && !TB_READONLY.has(tool) && !(tool === 'phone_files' && ['list', 'read', 'search', 'info'].includes(a && a.action))) {
        const card = push(chat, { kind: 'tool', tool: 'tool_test', args: call, state: 'run', status: 'Waiting for you', started: Date.now() });
        const ok = await approve(chat, card, 'Test of ' + t.name + ' wants to run ' + tool + ' ' + clipText(JSON.stringify(a || {}), 160), tool.startsWith('phone_'));
        chat.items = chat.items.filter((i) => i !== card); touch(chat);
        if (!ok) { trace.push({ tool, ok: false, denied: true }); return { ok: false, error: 'The user denied this step of the test' }; }
      }
      r = await runTool(chat, call);
    }
    trace.push({ tool, ok: r && r.ok !== false });
    return r;
  };
  let res;
  if (t.kind === 'workflow') {
    const ctx = { args, steps: [], prev: null };
    Object.assign(ctx, args);
    res = { ok: true };
    for (let i = 0; i < t.impl.length; i++) {
      const step = t.impl[i];
      if (step.if != null && !fillTemplate(step.if, ctx)) { ctx.steps.push({ skipped: true }); continue; }
      const { tool, continue_on_error: cont, if: _if, ...rest } = step;
      const r = await inner(tool, fillTemplate(rest, ctx));
      ctx.steps.push({ result: r }); ctx.prev = r;
      if (r && r.ok === false && !cont) { res = { ok: false, error: 'Step ' + i + ' (' + tool + ') failed: ' + (r.error || 'error'), step: i }; break; }
    }
    if (res.ok) res = { ok: true, output: ctx.prev, steps: ctx.steps.length };
  } else {
    res = await runScript(t, args, inner, logs);
  }
  res.ms = Date.now() - started;
  if (logs.length) res.logs = logs;
  tbLog(t.name, { mode, version: t.version, args: clipText(JSON.stringify(args), 400), ok: res.ok !== false, ms: res.ms, error: res.error, output: clipText(JSON.stringify(res.output), 600), calls: trace });
  return res;
}

// ---- management tools (called by ChatGPT, MCP clients and the Tool Manager)
async function tbTool(chat, card, call) {
  const t = call.tool, name = String(call.name || '');
  const need = () => { const x = tbGet(name); if (!x) throw new Error('No custom tool named "' + name + '". Use tool_list.'); return x; };
  const summary = (x) => ({ name: x.name, description: x.description, kind: x.kind, version: x.version, status: x.status, enabled: x.enabled,
    permissions: x.perms, input_schema: x.input, output_schema: x.output, approve_each_run: !!x.approveEachRun });
  switch (t) {
    case 'tool_create': {
      if (!S.settings.perm.makeTools) return { ok: false, error: 'Tool building is turned off in Settings' };
      if (tbGet(call.name)) return { ok: false, error: 'A tool with that name exists. Use tool_edit.' };
      if (!TB_NAME.test(String(call.name || ''))) return { ok: false, error: 'name must be 3–40 chars: lowercase letters, digits and _, starting with a letter' };
      if (builtinNames().has(String(call.name))) return { ok: false, error: 'name collides with a built-in tool' };
      const x = tbNormalize(call);
      x.versions = [];
      tbAll().push(x);
      x.validation = await tbValidate(x);
      if (x.validation.ok) x.status = 'validated';
      tbSync();
      return { ok: true, created: x.name, version: x.version, status: x.status, validation: x.validation, next: x.validation.ok ? 'tool_test {name, args}' : 'fix the errors with tool_edit' };
    }
    case 'tool_edit': {
      const x = need();
      const old = snapshot(x);
      const y = tbNormalize(call, x);
      y.versions = [old, ...(x.versions || [])].slice(0, TB_LIMITS.maxVersions);
      y.name = x.name;
      Object.assign(x, y);
      x.validation = await tbValidate(x);
      if (x.validation.ok) x.status = 'validated';
      tbSync();
      return { ok: true, edited: x.name, version: x.version, status: x.status, validation: x.validation, note: 'Edits disable the tool until it is tested and registered again.' };
    }
    case 'tool_validate': {
      const x = need();
      x.validation = await tbValidate(x);
      if (x.validation.ok && x.status === 'draft') x.status = 'validated';
      save();
      return Object.assign({ name: x.name }, x.validation);
    }
    case 'tool_test': {
      const x = need();
      if (!x.validation || !x.validation.ok || x.validation.version !== x.version) {
        x.validation = await tbValidate(x);
        if (!x.validation.ok) { save(); return { ok: false, error: 'Validation failed', validation: x.validation }; }
      }
      const r = await tbExecute(chat, x, call.args || {}, 'test');
      x.test = { ok: r.ok !== false, version: x.version, t: Date.now(), args: call.args || {}, result: clipText(JSON.stringify(r), 1500) };
      if (x.test.ok && x.status !== 'registered') x.status = 'tested';
      save();
      return { ok: r.ok !== false, tested: x.name, version: x.version, result: r, next: x.test.ok ? 'tool_register {name}' : 'fix it with tool_edit and test again' };
    }
    case 'tool_register': {
      const x = need();
      if (!x.validation || !x.validation.ok || x.validation.version !== x.version) return { ok: false, error: 'Validate this version first (tool_validate)' };
      if (!x.test || !x.test.ok || x.test.version !== x.version) return { ok: false, error: 'This version has no passing test. Run tool_test first.' };
      const side = (x.perms || []).filter((p) => !TB_READONLY.has(p));
      if (!card.byUser && !(await approve(chat, card, 'Register custom tool "' + x.name + '" v' + x.version + (side.length ? ' — it can use: ' + side.join(', ') : ' (read-only)')))) return { ok: false, error: 'The user declined registering this tool' };
      x.status = 'registered'; x.enabled = true; x.registered = Date.now();
      tbSync();
      return { ok: true, registered: x.name, version: x.version, note: 'It is now in your tool list and the MCP manifest. Call it directly: {"tool":"' + x.name + '", …args}' };
    }
    case 'tool_execute': {
      const x = need();
      return tbRunRegistered(chat, card, x, call.args || {});
    }
    case 'tool_list': return { ok: true, tools: tbAll().map(summary), builtin: [...builtinNames()].filter((n) => !TB_MGMT.includes(n)) };
    case 'tool_inspect': { const x = need(); return { ok: true, ...summary(x), implementation: x.impl, validation: x.validation, test: x.test, versions: (x.versions || []).map((v) => ({ version: v.version, note: v.note, status: v.status, updated: v.updated })) }; }
    case 'tool_enable': {
      const x = need();
      if (x.status !== 'registered') return { ok: false, error: 'Only registered tools can be enabled (validate → test → register)' };
      x.enabled = true; tbSync(); return { ok: true, enabled: x.name };
    }
    case 'tool_disable': { const x = need(); x.enabled = false; tbSync(); return { ok: true, disabled: x.name }; }
    case 'tool_delete': {
      const x = need();
      if (!card.byUser && !(await approve(chat, card, 'Delete custom tool "' + x.name + '" and its ' + (x.versions || []).length + ' older versions'))) return { ok: false, error: 'The user declined' };
      S.settings.customTools = tbAll().filter((y) => y !== x); tbSync();
      return { ok: true, deleted: x.name };
    }
    case 'tool_rollback': {
      const x = need();
      const v = (x.versions || []).find((s) => s.version === (call.version | 0)) || (call.version == null ? (x.versions || [])[0] : null);
      if (!v) return { ok: false, error: 'No such version. Versions: ' + (x.versions || []).map((s) => s.version).join(', ') };
      const current = snapshot(x);
      const restored = Object.assign(JSON.parse(JSON.stringify(v)), { versions: [current, ...(x.versions || []).filter((s) => s !== v)].slice(0, TB_LIMITS.maxVersions) });
      restored.note = 'rolled back to v' + v.version;
      // A restored version keeps its own validation and test results; if it was registered it stays usable.
      Object.keys(x).forEach((k) => delete x[k]);
      Object.assign(x, restored);
      tbSync();
      return { ok: true, name: x.name, version: x.version, status: x.status, enabled: x.enabled };
    }
    case 'tool_export': {
      const x = need();
      const data = { format: 'chat-fusion-tool', formatVersion: 1, tool: { name: x.name, description: x.description, kind: x.kind, input_schema: x.input, output_schema: x.output,
        [x.kind === 'workflow' ? 'steps' : 'code']: x.impl, permissions: x.perms, timeout_ms: x.timeoutMs, approve_each_run: !!x.approveEachRun, version: x.version } };
      const json = JSON.stringify(data, null, 2);
      const path = projectById(chat.projectId).folder + '/tools/' + x.name + '.fusion-tool.json';
      const w = J(Native.write(path, json));
      return { ok: true, path: w.ok ? path : null, json: data };
    }
    case 'tool_import': {
      let data = call.json;
      if (!data && call.path) { const r = J(Native.read(inProject(chat, call.path), 0, 0)); if (!r.ok) return r; data = r.text; }
      if (typeof data === 'string') data = J(data);
      const def = data && (data.tool || data);
      if (!def || !def.name) return { ok: false, error: 'Not a Chat Fusion tool export' };
      if (tbGet(def.name)) return { ok: false, error: 'A tool named "' + def.name + '" already exists' };
      if (!TB_NAME.test(String(def.name)) || builtinNames().has(String(def.name))) return { ok: false, error: 'Invalid or reserved tool name' };
      const x = tbNormalize(Object.assign({}, def, { note: 'imported' }));
      x.versions = [];
      tbAll().push(x);
      x.validation = await tbValidate(x);
      if (x.validation.ok) x.status = 'validated';
      tbSync();
      return { ok: true, imported: x.name, status: x.status, validation: x.validation, note: 'Imported tools start disabled. Test and register before use.' };
    }
    case 'tool_logs': {
      const logs = S.toolLogs || {};
      const lim = Math.min(50, call.limit | 0 || 10);
      if (name) return { ok: true, name, logs: (logs[name] || []).slice(0, lim) };
      return { ok: true, logs: Object.fromEntries(Object.entries(logs).map(([k, v]) => [k, v.slice(0, lim)])) };
    }
  }
  return { ok: false, error: 'Unknown tool ' + t };
}
async function tbRunRegistered(chat, card, x, args) {
  if (x.status !== 'registered') return { ok: false, error: x.name + ' is not registered yet' };
  if (!x.enabled) return { ok: false, error: x.name + ' is disabled in the Tool Manager' };
  if (x.approveEachRun && !(await approve(chat, card, 'Run custom tool ' + x.name + ' ' + clipText(JSON.stringify(args), 160)))) return { ok: false, error: 'The user denied this run' };
  return tbExecute(chat, x, args, 'run');
}

// ---- themes
// The AI gives one or two seed colours; the engine builds a complete, consistent palette for BOTH
// dark and light mode from them (surfaces, text, lines, accent tints, send button), checks
// contrast, and writes it as a <style> rule per mode so switching modes never mixes palettes.
const THEME_VARS = ['--page', '--card', '--popover', '--ink', '--soft', '--faint', '--line', '--hover', '--sunk', '--track', '--edge', '--raise', '--accent', '--accent-wash', '--accent-edge',
  '--green', '--green-wash', '--red', '--red-wash', '--warn-ink', '--warn-wash', '--warn-line', '--send', '--send-ink', '--knob-off', '--knob-on', '--sidebar',
  '--r-xs', '--r-sm', '--r-md', '--r-lg', '--r-xl', '--bubble', '--bubble-ink', '--heading', '--link'];
const THEME_VALUE = /^(#[0-9a-f]{3}|#[0-9a-f]{6}|rgb\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*\)|\d{1,2}px)$/i;
const C = {
  parse(v) {
    v = String(v).trim();
    let m = v.match(/^#([0-9a-f]{3})$/i); if (m) return m[1].split('').map((x) => parseInt(x + x, 16));
    m = v.match(/^#([0-9a-f]{6})$/i); if (m) return [0, 2, 4].map((i) => parseInt(m[1].slice(i, i + 2), 16));
    m = v.match(/^rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$/i); if (m) return [m[1], m[2], m[3]].map((x) => Math.min(255, +x));
    return null;
  },
  hex(c) { return '#' + c.map((x) => Math.round(Math.max(0, Math.min(255, x))).toString(16).padStart(2, '0')).join('').toUpperCase(); },
  hsl(c) {
    const [r, g, b] = c.map((x) => x / 255), mx = Math.max(r, g, b), mn = Math.min(r, g, b), l = (mx + mn) / 2;
    if (mx === mn) return [0, 0, l * 100];
    const d = mx - mn, s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    const h = mx === r ? (g - b) / d + (g < b ? 6 : 0) : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
    return [h * 60, s * 100, l * 100];
  },
  rgb(h, s, l) {
    s /= 100; l /= 100;
    const k = (n) => (n + h / 30) % 12, a = s * Math.min(l, 1 - l);
    return [0, 8, 4].map((n) => 255 * (l - a * Math.max(-1, Math.min(k(n) - 3, 9 - k(n), 1))));
  },
  mix(a, b, t) { return a.map((x, i) => x + (b[i] - x) * t); },
  lum(c) { const f = (x) => { x /= 255; return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); },
  contrast(a, b) { const x = C.lum(a), y = C.lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); },
};
function makePalette(mode, accentHex, pageHex, style) {
  style = style || {};
  const ac = C.parse(accentHex), [h, s0] = C.hsl(ac), sat = Math.min(s0, 90);
  const textSat = style.text === 'neutral' ? 3 : style.text === 'tinted' || style.text === 'accent' ? 30 : 12;
  const tone = (l, sCap) => C.rgb(h, Math.min(sat, sCap), l);
  const v = {};
  let page = pageHex ? C.parse(pageHex) : null;
  if (mode === 'dark') {
    const pl = page ? C.hsl(page)[2] : 9;
    page = page || tone(9, 22);
    const up = (d, sc) => C.rgb(h, Math.min(sat, sc == null ? 16 : sc), Math.min(40, pl + d));
    Object.assign(v, { '--page': page, '--sidebar': up(-1.5), '--sunk': up(2.5), '--card': up(6), '--raise': up(7), '--popover': up(8), '--hover': up(10), '--line': up(11, 10), '--edge': up(13, 10), '--track': up(17, 10),
      '--ink': tone(94, textSat), '--soft': tone(76, textSat * 0.85), '--faint': tone(60, textSat * 0.7) });
    // Accent: a light tone of the hue that stays readable on the page.
    let acc = ac, L = C.hsl(ac)[2];
    while (C.contrast(acc, page) < 6 && L < 92) { L += 3; acc = C.rgb(h, Math.max(35, Math.min(s0, 75)), L); }
    Object.assign(v, { '--accent': acc, '--accent-wash': C.mix(page, acc, 0.16), '--accent-edge': C.mix(page, acc, 0.38), '--send': acc, '--send-ink': [12, 12, 14],
      '--knob-off': C.mix(page, tone(94, 12), 0.45), '--knob-on': [12, 12, 14] });
  } else {
    page = page || tone(97, 20);
    Object.assign(v, { '--page': page, '--card': [255, 255, 255], '--popover': [255, 255, 255], '--raise': [255, 255, 255], '--sidebar': tone(95, 18), '--sunk': tone(96.5, 18), '--hover': tone(94, 18),
      '--line': tone(89, 12), '--edge': tone(86, 12), '--track': tone(83, 12), '--ink': tone(7, textSat + 6), '--soft': tone(34, textSat * 0.7), '--faint': tone(44, textSat * 0.5) });
    let acc = ac, L = C.hsl(ac)[2];
    while (C.contrast(acc, [255, 255, 255]) < 4.5 && L > 15) { L -= 3; acc = C.rgb(h, Math.max(35, Math.min(s0, 80)), L); }
    Object.assign(v, { '--accent': acc, '--accent-wash': C.mix([255, 255, 255], acc, 0.09), '--accent-edge': C.mix([255, 255, 255], acc, 0.28), '--send': tone(7, 18), '--send-ink': [255, 255, 255],
      '--knob-off': [255, 255, 255], '--knob-on': [255, 255, 255] });
  }
  // Foreground extras: user bubble, headings and links follow the accent when asked.
  const acc = v['--accent'];
  v['--link'] = acc;
  v['--heading'] = style.text === 'accent' ? acc : v['--ink'];
  if (style.bubble === 'solid') { v['--bubble'] = mode === 'dark' ? acc : C.mix(acc, [0, 0, 0], 0); v['--bubble-ink'] = C.contrast(acc, [12, 12, 14]) >= 4.5 ? [12, 12, 14] : [255, 255, 255]; }
  else if (style.bubble === 'accent') { v['--bubble'] = C.mix(v['--page'], acc, mode === 'dark' ? 0.26 : 0.14); v['--bubble-ink'] = v['--ink']; }
  else { v['--bubble'] = v['--card']; v['--bubble-ink'] = v['--ink']; }
  if (style.text === 'accent' && C.contrast(acc, v['--page']) < 4.5) v['--heading'] = v['--ink'];
  for (const k of Object.keys(v)) v[k] = C.hex(v[k]);
  return v;
}
function checkPalette(v) {
  const g = (k) => C.parse(v[k]), errs = [];
  const need = [['--bubble-ink', '--bubble', 4.5], ['--heading', '--page', 4.5], ['--link', '--page', 3], ['--ink', '--page', 7], ['--ink', '--card', 7], ['--soft', '--card', 4.5], ['--faint', '--card', 3], ['--send-ink', '--send', 4.5], ['--accent', '--page', 3], ['--ink', '--popover', 7]];
  for (const [a, b, min] of need) { const r = C.contrast(g(a), g(b)); if (r < min) errs.push(a + ' on ' + b + ' has contrast ' + r.toFixed(1) + ' (needs ' + min + ')'); }
  return errs;
}
function buildTheme(spec) {
  const accent = spec.accent, page = spec.page;
  const pageDark = page ? C.lum(C.parse(page)) < 0.18 : null;
  const out = {};
  for (const mode of ['dark', 'light']) {
    const usePage = page && (mode === 'dark') === pageDark ? page : null;
    const v = makePalette(mode, accent, usePage, spec.style);
    for (const [k, val] of Object.entries((spec.overrides || {})[mode] || {})) v[k] = val;
    out[mode] = v;
  }
  return out;
}
function applyTheme(animate) {
  const r = document.documentElement;
  for (const v of THEME_VARS) r.style.removeProperty(v); // older builds wrote inline styles
  let t = S.settings.customTheme;
  if (t && t.vars && !t.modes) { // migrate a v3.5/3.6 theme
    t = S.settings.customTheme = { name: t.name, spec: { accent: t.vars['--accent'] || '#B0CBED', page: t.vars['--page'] }, t: t.t };
  }
  if (t && t.spec && !t.modes) t.modes = buildTheme(t.spec);
  let el = document.getElementById('ai-theme');
  if (!el) { el = document.createElement('style'); el.id = 'ai-theme'; document.head.append(el); }
  if (animate) { r.classList.add('theme-anim'); clearTimeout(applyTheme.t); applyTheme.t = setTimeout(() => r.classList.remove('theme-anim'), 500); }
  particlesRun(t && t.particles, t && t.modes ? t.modes[S.settings.theme] : null);
  el.textContent = !t || !t.modes ? '' : ['dark', 'light'].map((m) => ":root[data-theme='" + m + "'] {" +
    Object.entries(t.modes[m]).filter(([k, v]) => THEME_VARS.includes(k) && THEME_VALUE.test(v)).map(([k, v]) => k + ':' + v).join(';') + '}').join('\n');
}
function themeTool(call) {
  const cur = S.settings.customTheme;
  if (call.tool === 'theme_get') {
    const cs = getComputedStyle(document.documentElement);
    return { ok: true, name: cur ? cur.name : 'default', mode: S.settings.theme, seeds: cur ? cur.spec : null,
      vars: Object.fromEntries(THEME_VARS.map((v) => [v, cs.getPropertyValue(v).trim()])),
      style: cur ? cur.spec.style : {}, particles: cur ? cur.particles : null,
      how: 'theme_set {accent:"#hex", page?:"#hex", text?: neutral|soft|tinted|accent, bubble?: card|accent|solid, particles?: {type, amount, speed} | "none", name?} builds the whole palette for dark and light mode. Optional vars:{…} fine-tunes the current mode and must keep contrast.' };
  }
  if (call.tool === 'theme_reset') {
    S.settings.previousTheme = cur || null; S.settings.customTheme = null; save(); applyTheme(true);
    return { ok: true, theme: 'default' };
  }
  const vars = call.vars || {};
  const accent = call.accent || vars['--accent'] || (cur && cur.spec.accent) || (S.settings.theme === 'dark' ? '#B0CBED' : '#486F9D');
  const page = call.page || vars['--page'] || (call.accent && !call.page ? null : cur && cur.spec.page) || null;
  const errors = [];
  if (!C.parse(accent)) errors.push('accent must be a solid colour: #RGB, #RRGGBB or rgb(r,g,b)');
  if (page && !C.parse(page)) errors.push('page must be a solid colour');
  if (/gradient|url\(|glow|shadow/i.test(JSON.stringify(call))) errors.push('only solid colours: no gradients, images, glow or shadows');
  const fine = {};
  for (const [k, v] of Object.entries(vars)) {
    if (k === '--accent' || k === '--page') continue;
    if (!THEME_VARS.includes(k)) errors.push(k + ' is not a theme variable');
    else if (!THEME_VALUE.test(String(v).trim())) errors.push(k + ': "' + v + '" is not a solid colour or px radius');
    else fine[k] = /px$/.test(v) ? String(v).trim() : C.hex(C.parse(v));
  }
  if (errors.length) return { ok: false, error: 'Nothing changed', problems: errors };
  const style = Object.assign({}, (cur && cur.spec.style) || {});
  if (call.text) { if (!['neutral', 'soft', 'tinted', 'accent'].includes(call.text)) return { ok: false, error: 'text must be neutral, soft, tinted or accent' }; style.text = call.text; }
  if (call.bubble) { if (!['card', 'accent', 'solid'].includes(call.bubble)) return { ok: false, error: 'bubble must be card, accent or solid' }; style.bubble = call.bubble; }
  let particles = cur && cur.particles || null;
  if (call.particles !== undefined) {
    const pc = typeof call.particles === 'string' ? { type: call.particles } : (call.particles || { type: 'none' });
    if (!PARTICLE_TYPES.includes(pc.type)) return { ok: false, error: 'particles.type must be one of ' + PARTICLE_TYPES.join(', ') };
    particles = pc.type === 'none' ? null : { type: pc.type, amount: ['low', 'medium', 'high'].includes(pc.amount) ? pc.amount : 'medium', speed: ['slow', 'normal', 'fast'].includes(pc.speed) ? pc.speed : 'normal' };
  }
  const spec = { style, accent: C.hex(C.parse(accent)), page: page ? C.hex(C.parse(page)) : null,
    overrides: Object.keys(fine).length ? { [S.settings.theme]: fine } : (cur && cur.spec.overrides) || undefined };
  const modes = buildTheme(spec);
  const problems = ['dark', 'light'].flatMap((m) => checkPalette(modes[m]).map((e) => m + ': ' + e));
  if (problems.length) return { ok: false, error: 'Nothing changed: the result would be hard to read', problems };
  S.settings.previousTheme = cur || null;
  S.settings.customTheme = { name: String(call.name || (cur && cur.name) || 'Custom').slice(0, 40), spec, modes, particles, t: Date.now() };
  save(); applyTheme(true);
  toast('Theme “' + S.settings.customTheme.name + '” applied', { label: 'Undo', fn: () => { S.settings.customTheme = S.settings.previousTheme || null; save(); applyTheme(true); } });
  return { ok: true, name: S.settings.customTheme.name, mode: S.settings.theme, palette: modes[S.settings.theme], note: 'Both dark and light mode were updated. The user can undo from the toast or Settings → Appearance.' };
}

// ---- Settings → Appearance rows (the same engine the AI uses)
function appearanceRows(rerender) {
  const cur = S.settings.customTheme, st = (cur && cur.spec.style) || {};
  const set = (o) => { const r = themeTool(Object.assign({ tool: 'theme_set' }, o)); if (!r.ok) toast(r.error + (r.problems ? ': ' + r.problems[0] : '')); rerender(); };
  const accent = cur ? cur.spec.accent : '#B0CBED';
  return [
    h('div', { class: 'setting' }, h('span', { class: 't' }, 'Accent colour', h('small', {}, 'Builds matching text, cards, bubbles and buttons')),
      h('input', { type: 'color', class: 'color-pick', value: /^#[0-9A-F]{6}$/i.test(accent) ? accent : '#B0CBED', onchange: (e) => set({ accent: e.target.value }) })),
    seg('Text', null, st.text || 'soft', [['neutral', 'Neutral'], ['soft', 'Soft'], ['tinted', 'Tinted'], ['accent', 'Accent']], (v) => set({ text: v }), rerender),
    seg('Your messages', null, st.bubble || 'card', [['card', 'Plain'], ['accent', 'Tinted'], ['solid', 'Accent']], (v) => set({ bubble: v }), rerender),
    seg('Particles', null, (cur && cur.particles && cur.particles.type) || 'none', [['none', 'Off'], ['dots', 'Dots'], ['snow', 'Snow'], ['bubbles', 'Bubbles'], ['stars', 'Stars']], (v) => set({ particles: v }), rerender),
    cur && cur.particles ? seg('Particle amount', null, cur.particles.amount, [['low', 'Low'], ['medium', 'Medium'], ['high', 'High']], (v) => set({ particles: Object.assign({}, cur.particles, { amount: v }) }), rerender) : null,
  ];
}

// ---- particles: a light canvas layer behind the chat (solid colours, no glow)
const PARTICLE_TYPES = ['none', 'dots', 'snow', 'bubbles', 'stars', 'confetti', 'rain', 'fireflies'];
const particleState = { raf: 0, canvas: null, list: [], cfg: null, last: 0 };
function particlesRun(cfg, palette) {
  const ps = particleState;
  cancelAnimationFrame(ps.raf); ps.raf = 0;
  const reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (!cfg || reduce) { if (ps.canvas) ps.canvas.remove(); ps.canvas = null; return; }
  if (!ps.canvas) { ps.canvas = document.createElement('canvas'); ps.canvas.id = 'particles'; ps.canvas.setAttribute('aria-hidden', 'true'); document.body.prepend(ps.canvas); }
  const cv = ps.canvas, dpr = Math.min(2, window.devicePixelRatio || 1);
  const size = () => { cv.width = innerWidth * dpr; cv.height = innerHeight * dpr; };
  size(); window.onresize = size;
  const cs = getComputedStyle(document.documentElement);
  const acc = (palette && palette['--accent']) || cs.getPropertyValue('--accent').trim() || '#B0CBED';
  const ink = (palette && palette['--ink']) || cs.getPropertyValue('--ink').trim() || '#ECEEEB';
  const colors = cfg.type === 'confetti' ? [acc, ink, C.hex(C.mix(C.parse(acc), [255, 255, 255], 0.4)), C.hex(C.mix(C.parse(acc), [0, 0, 0], 0.25))] : cfg.type === 'snow' ? [ink] : [acc, ink];
  const n = { low: 16, medium: 32, high: 56 }[cfg.amount] || 32, sp = { slow: 0.5, normal: 1, fast: 1.8 }[cfg.speed] || 1;
  const W = () => cv.width, H = () => cv.height;
  const spawn = (top) => {
    const r = (cfg.type === 'bubbles' ? 3 + Math.random() * 7 : cfg.type === 'rain' ? 1 : cfg.type === 'confetti' ? 3 + Math.random() * 3 : 1 + Math.random() * 2.2) * dpr;
    const fall = ['snow', 'confetti', 'rain'].includes(cfg.type), rise = cfg.type === 'bubbles';
    return { x: Math.random() * W(), y: top ? (rise ? H() + r * 4 : -r * 4) : Math.random() * H(), r,
      vx: (Math.random() - 0.5) * 0.25 * dpr * sp, vy: (fall ? (cfg.type === 'rain' ? 6 : 0.5 + Math.random() * 0.7) : rise ? -(0.3 + Math.random() * 0.5) : (Math.random() - 0.5) * 0.25) * dpr * sp,
      a: 0.18 + Math.random() * 0.32, c: colors[(Math.random() * colors.length) | 0], rot: Math.random() * 6.28, vr: (Math.random() - 0.5) * 0.06, ph: Math.random() * 6.28 };
  };
  ps.list = Array.from({ length: n }, () => spawn(false));
  const ctx = cv.getContext('2d');
  const frame = (ts) => {
    ps.raf = requestAnimationFrame(frame);
    if (document.hidden || ts - ps.last < 33) return; // ~30 fps is plenty for a backdrop
    ps.last = ts;
    ctx.clearRect(0, 0, W(), H());
    for (let i = 0; i < ps.list.length; i++) {
      const p = ps.list[i];
      p.x += p.vx + (cfg.type === 'snow' ? Math.sin(ts / 1400 + p.ph) * 0.25 * dpr : 0); p.y += p.vy; p.rot += p.vr;
      if (p.y > H() + 20 || p.y < -40 || p.x < -20 || p.x > W() + 20) { if (['dots', 'stars', 'fireflies'].includes(cfg.type)) { p.x = (p.x + W()) % W(); p.y = (p.y + H()) % H(); } else ps.list[i] = spawn(true); continue; }
      let alpha = p.a;
      if (cfg.type === 'stars' || cfg.type === 'fireflies') alpha *= 0.55 + 0.45 * Math.sin(ts / (cfg.type === 'stars' ? 900 : 600) + p.ph);
      ctx.globalAlpha = Math.max(0, alpha);
      ctx.fillStyle = p.c; ctx.strokeStyle = p.c;
      if (cfg.type === 'bubbles') { ctx.lineWidth = dpr; ctx.beginPath(); ctx.arc(p.x, p.y, p.r, 0, 6.283); ctx.stroke(); }
      else if (cfg.type === 'rain') { ctx.fillRect(p.x, p.y, p.r, 9 * dpr); }
      else if (cfg.type === 'confetti') { ctx.save(); ctx.translate(p.x, p.y); ctx.rotate(p.rot); ctx.fillRect(-p.r, -p.r / 2, p.r * 2, p.r); ctx.restore(); }
      else if (cfg.type === 'stars') { const r = p.r; ctx.fillRect(p.x - r, p.y - r / 4, r * 2, r / 2); ctx.fillRect(p.x - r / 4, p.y - r, r / 2, r * 2); }
      else { ctx.beginPath(); ctx.arc(p.x, p.y, p.r, 0, 6.283); ctx.fill(); }
    }
    ctx.globalAlpha = 1;
  };
  ps.raf = requestAnimationFrame(frame);
}

// ---- phone files (shared storage)
function sdOn() { const r = J(Native.sdStatus ? Native.sdStatus() : '{}'); return !!r.granted; }
async function filesTool(chat, card, call) {
  const p = S.settings.perm, a = String(call.action || 'list');
  if (p.files === 'off') return { ok: false, error: 'Phone files are turned off in Settings' };
  if (!sdOn()) return { ok: false, error: 'Full file access is not granted. The user can turn it on in Settings → Phone files.' };
  const path = String(call.path || '/sdcard');
  const writes = { write: 'Write ' + path, mkdir: 'Create folder ' + path, move: 'Move ' + path + ' → ' + call.to };
  if (a === 'delete') {
    const info = J(Native.sdInfo(path));
    if (!info.ok) return info;
    const what = 'DELETE ' + info.path + (info.dir ? ' (folder, ' + info.files + ' files, ' : ' (') + fmtBytes(info.bytes) + ')';
    if (!(await approve(chat, card, what))) return { ok: false, error: 'The user denied this delete' };
    return J(Native.sdDelete(path));
  }
  if (writes[a] && p.files === 'ask' && !rtOf(chat).allowFiles && !(await approve(chat, card, writes[a]))) return { ok: false, error: 'The user denied this' };
  card.state = 'run'; card.status = 'Running'; touch(chat);
  switch (a) {
    case 'list': return J(Native.sdList(path));
    case 'read': return J(Native.sdRead(path));
    case 'info': return J(Native.sdInfo(path));
    case 'mkdir': return J(Native.sdMkdir(path));
    case 'write': return J(Native.sdWrite(path, String(call.content || '')));
    case 'move': return J(Native.sdMove(path, String(call.to || '')));
    case 'search': return nativeAsync('sdSearch', path, String(call.name || ''), String(call.text || ''));
  }
  return { ok: false, error: 'action must be list, read, write, mkdir, move, search, info or delete' };
}
function fmtBytes(n) { return n > 1e9 ? (n / 1e9).toFixed(1) + ' GB' : n > 1e6 ? (n / 1e6).toFixed(1) + ' MB' : n > 1e3 ? Math.round(n / 1e3) + ' KB' : (n | 0) + ' B'; }

// ---- extra routing for runTool (called from app.js before its own switch)
async function extraTool(chat, card, call) {
  const t = call.tool;
  if (TB_MGMT.includes(t)) {
    if (!S.settings.perm.makeTools && !['tool_list', 'tool_inspect', 'tool_logs'].includes(t)) return { ok: false, error: 'Tool building is turned off in Settings' };
    return tbTool(chat, card, call);
  }
  if (t === 'theme_set' || t === 'theme_get' || t === 'theme_reset') {
    if (!S.settings.perm.theme && t !== 'theme_get') return { ok: false, error: 'Theme changes are turned off in Settings' };
    return themeTool(call);
  }
  if (t === 'phone_files') return filesTool(chat, card, call);
  if (t === 'shizuku_exec') return shizukuTool(chat, card, call);
  const x = tbGet(t);
  if (x) { const { tool, ...args } = call; return tbRunRegistered(chat, card, x, call.args && Object.keys(args).length === 1 ? call.args : args); }
  return undefined;
}

// ---- prompt text for the tool list
function builderToolLines() {
  const p = S.settings.perm, out = [];
  if ((p.shizuku || 'ask') !== 'off' && shizukuReady()) out.push('shizuku_exec {command, timeout?: 60} — run a shell command as Android\'s ' + (ui.shz.as || 'shell') + ' user through Shizuku: input tap X Y / input swipe (real screen pixels), input text, screencap -p /sdcard/x.png, am start, pm list packages, pm grant, settings get/put, cmd, dumpsys. Destructive commands (pm uninstall, rm -rf, wipe) only when the user asked for exactly that.');
  if (p.makeTools) out.push(
    'tool_create {name, description, input_schema, output_schema, permissions: [tool names it may call], steps: [{"tool": "...", ...}] OR code: "JS body"} — build a NEW reusable tool. Workflow steps can use {{param}}, {{steps.N.result.field}} and {{prev.field}}. Script code runs in a sandbox (no network, no eval) as an async function body with `args`, `await call(tool, args)`, `log(...)`, `sleep(ms)`; return the result.',
    'tool_edit {name, …fields} · tool_validate {name} · tool_test {name, args} (side-effecting steps ask the user) · tool_register {name} (needs a passing test; the user approves)',
    'tool_execute {name, args} · tool_list {} · tool_inspect {name} · tool_enable / tool_disable / tool_delete {name} · tool_rollback {name, version} · tool_export {name} · tool_import {json | path} · tool_logs {name?, limit?}');
  for (const x of tbLive()) {
    const props = Object.entries((x.input && x.input.properties) || {}).map(([k, v]) => k + ((x.input.required || []).includes(k) ? '' : '?') + ': ' + v.type);
    out.push(x.name + ' {' + props.join(', ') + '} — ' + x.description + ' (custom tool v' + x.version + ')');
  }
  return out;
}

// ---- MCP bridge
function mcpManifest() {
  const fake = { parent: null, projectId: (current() || {}).projectId || 'scratch' };
  const skip = new Set(['ask_user_to_run', 'update_plan', 'agents', 'session_finish']);
  const custom = new Map(tbLive().map((x) => [x.name, x]));
  const tools = [];
  for (const line of toolList(fake)) {
    for (const part of line.split(/ · | \/ /)) {
      const name = part.split(' ')[0];
      if (!/^[a-z_]+$/.test(name) || skip.has(name) || tools.some((x) => x.name === name)) continue;
      const c = custom.get(name);
      tools.push(c ? { name, description: c.description + ' (custom tool v' + c.version + ')', inputSchema: c.input, outputSchema: undefined }
        : { name, description: part.slice(name.length).trim().replace(/^—\s*/, ''), inputSchema: { type: 'object', additionalProperties: true } });
    }
  }
  return tools;
}
function tbSync() {
  save();
  if (Native.mcpTools) try { Native.mcpTools(JSON.stringify(mcpManifest())); } catch (e) { /* server off */ }
  if (ui.sheetOpen && ui.toolSheet) ui.toolSheet();
}
function mcpChat() {
  let c = S.chats.find((x) => x.mcp && !x.parent);
  if (!c) { c = newChat({ title: 'MCP client' }); c.mcp = true; c.title = 'MCP client'; c.primed = true; save(); }
  return c;
}
async function onMcpCall(d) {
  const chat = mcpChat();
  const call = Object.assign({}, d.args || {}, { tool: d.name });
  let res;
  chat.outImages = [];
  const readOnly = TB_READONLY.has(d.name) || d.name === 'tool_list' || d.name === 'tool_inspect' || d.name === 'tool_logs' || (d.name === 'phone_files' && ['list', 'read', 'search', 'info'].includes((d.args || {}).action));
  if (S.settings.mcp.askAll !== false && !readOnly) {
    const card = push(chat, { kind: 'tool', tool: d.name, args: call, state: 'run', status: 'Waiting for you', started: Date.now() });
    const ok = await approve(chat, card, 'MCP client wants to run ' + d.name + ' ' + clipText(JSON.stringify(d.args || {}), 200), true);
    chat.items = chat.items.filter((i) => i !== card); touch(chat);
    if (!ok) { Native.mcpReply(d.id, JSON.stringify({ content: [{ type: 'text', text: '{"ok":false,"error":"The phone\'s owner denied this call"}' }], isError: true })); return; }
  }
  try { res = await runTool(chat, call); } catch (e) { res = { ok: false, error: String(e.message || e) }; }
  const content = [{ type: 'text', text: JSON.stringify(res, null, 1).slice(0, 60000) }];
  for (const img of chat.outImages || []) { const b = Native.shotBase64(img.id); if (b) content.push({ type: 'image', data: b, mimeType: 'image/jpeg' }); }
  chat.outImages = [];
  Native.mcpReply(d.id, JSON.stringify({ content, isError: !!(res && res.ok === false) }));
}
function mcpStart(on) {
  S.settings.mcp.on = on; save();
  if (!on) { Native.mcpStop(); return { ok: true, running: false }; }
  const r = J(Native.mcpStart(S.settings.mcp.port | 0, JSON.stringify(mcpManifest())));
  if (!r.ok) { S.settings.mcp.on = false; save(); toast(r.error); }
  return r;
}
function mcpSheet() {
  const st = J(Native.mcpStatus());
  const token = Native.mcpToken();
  const url = st.running ? (st.urls || [])[0] : null;
  const port = h('input', { type: 'number', min: 1024, max: 65535, value: S.settings.mcp.port, onchange: (e) => { S.settings.mcp.port = Math.max(1024, Math.min(65535, e.target.value | 0)); save(); } });
  const cfg = url ? JSON.stringify({ mcpServers: { 'chat-fusion-phone': { type: 'http', url, headers: { Authorization: 'Bearer ' + token } } } }, null, 2) : '';
  openSheet('MCP server', [
    h('div', { class: 'status-line' }, h('span', { class: 'dot' + (st.running ? ' on' : '') }), st.running ? 'Running · ' + (st.calls || 0) + ' calls' : 'Off'),
    h('p', { class: 'lead', style: 'margin-top:12px' }, 'Lets an MCP client on your network (Claude Code, Codex, ChatGPT desktop connectors, Cursor…) use this phone\'s tools: the screen, taps, files, commands and your custom tools. Every call follows the same permissions and approvals as ChatGPT\'s calls; approvals appear in the "MCP client" chat.'),
    sw('Run the MCP server', 'Streamable HTTP on your Wi-Fi. Pair with the token below.', () => !!st.running, (v) => { mcpStart(v); mcpSheet(); }),
    h('label', { class: 'field' }, 'Port', port),
    st.running ? h('div', { class: 'group-title' }, 'Connect') : null,
    st.running ? h('div', { class: 'cmd-box' }, h('pre', {}, (st.urls || []).join('\n'))) : null,
    st.running ? h('div', { class: 'group-title' }, 'Client config') : null,
    st.running ? codeBlock(cfg, 'json') : null,
    h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill', onclick: () => { Native.copy(token); toast('Token copied'); } }, ic('key'), 'Copy token'),
      h('button', { class: 'btn-pill', onclick: () => { Native.mcpNewToken(); if (st.running) { mcpStart(false); mcpStart(true); } mcpSheet(); toast('New token — old clients are disconnected'); } }, ic('arrows-clockwise'), 'New token')),
    h('p', { class: 'fine lead', style: 'margin-top:10px' }, 'On Wi-Fi the server is plain HTTP: use it on a network you trust. Turn on Persistent mode so Android keeps it running in the background.'),
    sw('Ask before every MCP action', 'Anything that changes something (taps, writes, commands, Shizuku) waits for your OK on the phone. Reading stays automatic.', () => S.settings.mcp.askAll !== false, (v) => { S.settings.mcp.askAll = v; }),
    ...publicSection(st, token),
  ]);
}
function publicSection(st, token) {
  const tx = J(Native.termuxStatus ? Native.termuxStatus() : '{}');
  const pub = S.settings.mcp.publicUrl;
  const urlIn = h('input', { value: pub || '', placeholder: 'https://something.trycloudflare.com' });
  const result = h('div');
  const connector = pub && token ? pub + '/mcp/' + token : '';
  return [
    h('div', { class: 'group-title' }, 'Public access (ChatGPT, anywhere)'),
    h('p', { class: 'lead' }, 'ChatGPT\'s connectors run on OpenAI\'s servers, so they need a public HTTPS address. Chat Fusion makes one with a free Cloudflare tunnel running in Termux. The secret token goes in the URL because ChatGPT can\'t send custom headers — anyone with the full URL can use your phone, so keep it private and press New token when you\'re done.'),
    !st.running ? h('p', { class: 'warn' }, 'Turn the MCP server on first.') : null,
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '1'), h('div', {}, h('h3', {}, 'Termux'),
      h('p', {}, tx.installed ? (tx.permission ? 'Installed and allowed.' : 'Installed. Allow Chat Fusion to run commands in it. In Termux, also run once:') : 'Install Termux from F-Droid or GitHub (not the old Play Store version), open it once, then run:'),
      !tx.permission ? codeBlock("mkdir -p ~/.termux && echo 'allow-external-apps=true' >> ~/.termux/termux.properties && termux-reload-settings", 'bash') : null,
      tx.installed && !tx.permission ? h('div', { class: 'row' }, h('button', { class: 'btn-pill', onclick: () => termuxSheet() }, 'Set up Termux')) : null)),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '2'), h('div', {}, h('h3', {}, 'Start the tunnel'),
      h('p', {}, 'Opens a Termux session that installs cloudflared (first time) and starts the tunnel. The address comes back to this screen automatically. Keep the Termux session running.'),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', disabled: !(st.running && tx.installed) || null, onclick: () => { const r = J(Native.termuxTunnel(S.settings.mcp.port | 0)); toast(r.ok ? 'Starting the tunnel in Termux…' : r.error); } }, ic('globe'), 'Start public tunnel')),
      h('p', { class: 'fine lead' }, 'Or run it yourself and paste the https address below:'),
      codeBlock('cloudflared tunnel --url http://127.0.0.1:' + (S.settings.mcp.port | 0 || 8765), 'bash'),
      h('label', { class: 'field' }, 'Tunnel address', urlIn),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill', onclick: async () => { const r = await verifyTunnel(urlIn.value.trim()); result.replaceChildren(h('p', { class: r.ok ? 'fine lead' : 'warn' }, r.ok ? 'Verified: it reaches this phone (' + r.ms + ' ms).' : r.error)); if (r.ok) mcpSheet(); } }, ic('check-circle'), 'Verify')),
      result)),
    connector ? h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '3'), h('div', {}, h('h3', {}, 'Add it to ChatGPT'),
      h('p', {}, 'ChatGPT (web) → Settings → Apps & Connectors → Advanced settings → turn on Developer mode. Then Create (or Add connector), name it Chat Fusion, paste this URL, choose No authentication, tick that you trust it, and create. In a chat, pick it from + → More / Developer mode.'),
      h('div', { class: 'cmd-box' }, h('pre', {}, connector)),
      h('div', { class: 'ureq-actions' }, h('button', { class: 'btn-pill primary', onclick: () => { Native.copy(connector); toast('Connector URL copied'); } }, ic('copy'), 'Copy connector URL'),
        h('button', { class: 'btn-pill', onclick: () => { S.settings.mcp.publicUrl = null; save(); mcpSheet(); } }, 'Forget address')),
      h('p', { class: 'fine lead' }, 'Quick tunnels get a new address each time they start, so re-add the connector after restarting Termux. The same URL works in Claude (custom connector) and other MCP clients.'))) : null,
  ];
}
async function verifyTunnel(url) {
  const base = String(url || '').trim().replace(/\/+$/, '').replace(/\/mcp(\/.*)?$/, '');
  if (!/^https:\/\/[a-z0-9.-]+$/i.test(base)) return { ok: false, error: 'Paste the https address cloudflared printed (https://….trycloudflare.com)' };
  const r = await nativeAsync('mcpCheckTunnel', base.toLowerCase());
  if (r.ok) { S.settings.mcp.publicUrl = base.toLowerCase(); save(); }
  return r;
}
async function onTunnelUrl(d) {
  const r = await verifyTunnel(d.url);
  if (r.ok) { toast('Public tunnel ready'); Native.appToFront(); if (ui.sheetOpen) mcpSheet(); else mcpSheet(); }
  else toast('Tunnel address did not verify: ' + r.error);
}

// ---- Shizuku
function shizukuState() { ui.shz = J(Native.shizukuStatus ? Native.shizukuStatus() : '{}'); return ui.shz; }
function shizukuReady() { return !!(ui.shz || shizukuState()).granted; }
async function shizukuTool(chat, card, call) {
  const p = S.settings.perm, level = p.shizuku || 'ask';
  if (level === 'off') return { ok: false, error: 'Shizuku is turned off in Settings' };
  if (!shizukuState().granted) return { ok: false, error: ui.shz.running ? 'Chat Fusion has no Shizuku permission yet. The user can allow it in Settings → Shizuku.' : 'Shizuku is not running on this phone.' };
  const cmd = String(call.command || '').trim();
  if (!cmd) return { ok: false, error: 'command is required' };
  if (level === 'ask' && !rtOf(chat).allowShizuku && !(await approve(chat, card, 'Shizuku (' + (ui.shz.as || 'shell') + '): ' + cmd, true))) return { ok: false, error: 'The user denied this command' };
  card.state = 'run'; card.status = 'Running'; touch(chat);
  return nativeAsync('shizukuExec', cmd, Math.min(300, call.timeout | 0 || 60));
}
function shizukuSheet() {
  const st = shizukuState(), p = S.settings.perm;
  const out = h('div');
  const run = async (label, cmd) => {
    out.replaceChildren(h('p', { class: 'fine lead' }, label + '…'));
    const r = await nativeAsync('shizukuExec', cmd, 30);
    out.replaceChildren(h('p', { class: r.ok ? 'fine lead' : 'warn' }, r.ok ? label + ': done' : label + ': ' + (r.error || 'failed')), (r.stdout || r.stderr) ? codeBlock(String(r.stdout || r.stderr).trim(), 'text') : null);
    refreshPhone(); return r;
  };
  const pkg = Native.packageName ? Native.packageName() : 'io.chatfusion.mobile';
  const a11y = pkg + '/' + pkg + '.PhoneControlService';
  openSheet('Shizuku', [
    h('div', { class: 'status-line' }, h('span', { class: 'dot' + (st.granted ? ' on' : '') }),
      st.granted ? 'Connected as ' + st.as + ' (Shizuku v' + st.version + ')' : st.running ? 'Shizuku is running — permission needed' : st.installed ? 'Shizuku is installed but not running' : 'Shizuku is not installed'),
    h('p', { class: 'lead', style: 'margin-top:12px' }, 'Shizuku lets Chat Fusion run commands with ADB-level (shell) rights without root: real input events, screencap, managing apps and settings. ChatGPT gets a shizuku_exec tool, and you can use it to set things up below.'),
    !st.installed ? h('p', {}, 'Install Shizuku (by RikkaApps) from Google Play or GitHub, open it and start it with Wireless debugging (Android 11+) or root. Then come back here.') : null,
    st.installed && !st.running ? h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', onclick: () => Native.phoneOpenApp ? nativeAsync('phoneOpenApp', 'moe.shizuku.privileged.api') : null }, 'Open Shizuku')) : null,
    st.running && !st.granted ? h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', onclick: () => Native.shizukuRequest() }, ic('shield-check'), 'Allow Chat Fusion in Shizuku')) : null,
    h('div', { class: 'group-title' }, 'Permission'),
    seg('shizuku_exec', 'Shell commands from ChatGPT and MCP clients', p.shizuku || 'ask', [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.shizuku = v; }, shizukuSheet),
    st.granted ? h('div', { class: 'group-title' }, 'Set up with Shizuku') : null,
    st.granted ? h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill', onclick: () => run('Turn on phone control', "cur=$(settings get secure enabled_accessibility_services); case \"$cur\" in *" + a11y + "*) ;; null|'') settings put secure enabled_accessibility_services " + a11y + " ;; *) settings put secure enabled_accessibility_services \"$cur:" + a11y + "\" ;; esac; settings put secure accessibility_enabled 1") }, ic('device-mobile'), 'Turn on phone control'),
      h('button', { class: 'btn-pill', onclick: () => run('Allow all files access', 'appops set ' + pkg + ' MANAGE_EXTERNAL_STORAGE allow') }, ic('folder-open'), 'Allow all files access'),
      h('button', { class: 'btn-pill', onclick: () => run('Test', 'id; getprop ro.build.version.release') }, ic('play'), 'Test')) : null,
    out,
  ]);
}

// ---- persistent mode + check-ins
let lastCheckin = Date.now();
function persistentSet(on) { S.settings.persistent = on; save(); Native.persistent(on); }
function checkinTick() {
  const m = S.settings.checkinMin | 0;
  if (!S.settings.persistent || !m || !S.setup.signedIn) return;
  if (Date.now() - lastCheckin < m * 60000) return;
  if (S.chats.some((c) => c.status === 'running' || c.status === 'queued')) return;
  lastCheckin = Date.now();
  let c = S.chats.find((x) => x.checkin && !x.parent);
  if (!c) { c = newChat({ title: 'Check-ins' }); c.checkin = true; c.title = 'Check-ins'; save(); }
  const recent = S.chats.filter((x) => !x.parent && !x.checkin && !x.mcp).slice(0, 5)
    .map((x) => '- ' + (x.title || 'Chat') + ' [' + x.status + ']: ' + clipText(cleanReply(lastAssistant(x)), 200).replace(/\n/g, ' ')).join('\n');
  startTurn(c, '[Check-in ' + new Date().toLocaleTimeString() + '] You are the user\'s always-on assistant. Here is what is happening in their other chats:\n' + (recent || '- nothing yet') +
    '\n\nIf there is something genuinely useful to say right now (a reminder, a finished task to point out, a next step, a quick idea), say it in one or two short sentences, as if talking. You may call phone_state or phone_observe first if that helps. Otherwise reply with exactly NOTHING.');
}
function checkinReply(chat, reply) {
  if (!chat.checkin) return false;
  const text = String(reply || '').trim();
  if (!text || /^NOTHING\b/i.test(text)) return true;
  Native.notify('Chat Fusion', text.slice(0, 300));
  if (S.settings.bubble && ui.phone.enabled) Native.bubbleReply(text, 'done');
  if (S.settings.speakReplies || S.settings.checkinSpeak) Native.speak(text);
  return true;
}
function persistentSheet() {
  openSheet('Persistent mode', [
    h('p', { class: 'lead' }, 'Keeps Chat Fusion running in the background with an ongoing notification (with a Stop button), so your ChatGPT pages, the MCP server and check-ins stay alive.'),
    sw('Persistent mode', 'Android may still stop it in battery saver; allow "Unrestricted" battery for Chat Fusion if it does', () => !!S.settings.persistent, (v) => persistentSet(v)),
    seg('Check-ins', 'ChatGPT looks at your recent chats and speaks up only when it has something useful', String(S.settings.checkinMin | 0),
      [['0', 'Off'], ['15', '15 min'], ['30', '30 min'], ['60', '1 h']], (v) => { S.settings.checkinMin = +v; }, persistentSheet),
    sw('Say check-ins aloud', 'Text-to-speech, plus the bubble and a notification', () => !!S.settings.checkinSpeak, (v) => { S.settings.checkinSpeak = v; }),
    h('p', { class: 'fine lead', style: 'margin-top:8px' }, 'ChatGPT Web can\'t start a conversation by itself, so check-ins are the app asking it on a timer. Each check-in counts as a message on your plan.'),
  ]);
}
function phoneFilesSheet() {
  const st = J(Native.sdStatus ? Native.sdStatus() : '{}'), p = S.settings.perm;
  openSheet('Phone files', [
    h('div', { class: 'status-line' }, h('span', { class: 'dot' + (st.granted ? ' on' : '') }), st.granted ? 'All files access is on' : 'All files access is off'),
    h('p', { class: 'lead', style: 'margin-top:12px' }, 'Lets ChatGPT list, read, search, create folders, write, move and delete in your phone\'s shared storage (/sdcard: Download, Documents, DCIM, …). Other apps\' private data (Android/data) stays off-limits. Deleting always asks you first and shows what would be removed.'),
    !st.granted ? h('button', { class: 'btn-pill primary', onclick: () => Native.sdGrant() }, ic('folder-open'), st.supported ? 'Allow all files access' : 'Needs Android 11+') : null,
    seg('Changes', 'Creating, writing and moving', p.files, [['ask', 'Ask'], ['auto', 'Allow'], ['off', 'Off']], (v) => { p.files = v; }, phoneFilesSheet),
  ]);
}

// ---- Tool Manager UI
function toolManager() {
  ui.toolSheet = toolManager;
  const list = tbAll();
  const chip = (x) => h('span', { class: 'tag ' + (x.enabled ? 'ok' : x.status === 'registered' ? '' : 'draft') }, x.enabled ? 'on' : x.status);
  openSheet('Tool Manager', [
    h('p', { class: 'lead' }, 'Tools ChatGPT built for itself. New and edited tools must pass validation and a test, then you approve registering them. They run in a sandbox and can only call the tools they declare, under your normal permissions.'),
    sw('Let ChatGPT build tools', 'Offer tool_create and the other tool_* tools', () => !!S.settings.perm.makeTools, (v) => { S.settings.perm.makeTools = v; tbSync(); }),
    h('div', { class: 'group-title' }, list.length ? list.length + ' custom tools' : 'No custom tools yet'),
    ...list.map((x) => h('button', { class: 'menu-item', onclick: () => toolDetail(x.name) }, ic(x.kind === 'script' ? 'code' : 'flow-arrow'),
      h('span', { class: 't' }, x.name, h('small', {}, 'v' + x.version + ' · ' + clipText(x.description, 70))), chip(x), ic('caret-right'))),
    h('div', { class: 'ureq-actions', style: 'margin-top:12px' },
      h('button', { class: 'btn-pill', onclick: async () => { const t = Native.paste(); const r = await tbTool(current() || mcpChat(), { id: 'x', byUser: true }, { tool: 'tool_import', json: t }); toast(r.ok ? 'Imported ' + r.imported : r.error); toolManager(); } }, ic('download-simple'), 'Import from clipboard')),
  ], true);
}
// Why a tool-builder call failed, in one line.
function tbWhy(r) {
  const v = r.validation || r;
  if (v && Array.isArray(v.errors) && v.errors.length) return v.errors[0] + (v.errors.length > 1 ? ' (+' + (v.errors.length - 1) + ' more)' : '');
  if (r.result && r.result.error) return r.result.error;
  return r.error || 'no reason given';
}
// A readable result card: what happened, every error and warning, then the raw JSON.
function tbResultView(label, r) {
  const v = r.validation || (Array.isArray(r.errors) ? r : null);
  const ok = r.ok !== false;
  return h('div', { class: 'tb-result ' + (ok ? 'ok' : 'bad') },
    h('div', { class: 'tb-result-head' }, ic(ok ? 'check-circle' : 'warning'), h('b', {}, label[0].toUpperCase() + label.slice(1) + (ok ? ' passed' : ' failed'))),
    !ok && !(v && v.errors && v.errors.length) ? h('p', {}, tbWhy(r)) : null,
    v && v.errors && v.errors.length ? h('ul', { class: 'tb-errs' }, ...v.errors.map((e) => h('li', {}, e))) : null,
    v && v.warnings && v.warnings.length ? h('ul', { class: 'tb-warns' }, ...v.warnings.map((e) => h('li', {}, e))) : null,
    r.next ? h('p', { class: 'fine' }, 'Next: ' + r.next) : null,
    h('details', {}, h('summary', {}, 'Details'), codeBlock(JSON.stringify(r, null, 2), 'json')));
}
function toolDetail(name) {
  const x = tbGet(name);
  if (!x) return toolManager();
  ui.toolSheet = () => toolDetail(name);
  const chat = current() || mcpChat();
  const src = h('textarea', { class: 'code-edit', spellcheck: 'false', rows: 12 }, x.kind === 'workflow' ? JSON.stringify(x.impl, null, 2) : x.impl);
  const schema = h('textarea', { class: 'code-edit', spellcheck: 'false', rows: 6 }, JSON.stringify(x.input, null, 2));
  const sample = () => Object.fromEntries(Object.entries((x.input && x.input.properties) || {}).map(([k, v]) => [k, ({ number: 0, integer: 0, boolean: false, array: [], object: {} })[v && v.type] ?? '']));
  const testArgs = h('input', { value: JSON.stringify((x.test && x.test.args) || sample()), placeholder: '{"query": "…"}' });
  const out = h('div');
  const builtin = [...builtinNames()].filter((n) => !TB_NEVER.has(n) && n !== x.name).concat(tbAll().filter((y) => y.name !== x.name).map((y) => y.name));
  const logs = ((S.toolLogs || {})[x.name] || []).slice(0, 15);
  // The sheet re-renders after most actions, so the last result is kept per tool and shown again.
  const show = () => { const last = (ui.tbLast || {})[x.name]; out.replaceChildren(last ? tbResultView(last.label, last.r) : ''); };
  const act = async (call, label) => {
    const k = String(call.tool || '').replace(/^tool_/, '');
    label = label || ({ validate: 'Validation', test: 'Test', register: 'Registration', edit: 'Save', enable: 'Enable', disable: 'Disable', export: 'Export', rollback: 'Restore', delete: 'Delete' })[k] || k;
    out.replaceChildren(h('p', { class: 'fine lead' }, label + '…'));
    let r;
    try { r = await tbTool(chat, { id: 'mgr-' + Date.now(), byUser: true }, Object.assign({ name: x.name }, call)); }
    catch (e) { r = { ok: false, error: String(e && e.message || e) }; }
    (ui.tbLast = ui.tbLast || {})[x.name] = { label, r };
    show();
    if (r.ok === false) toast(label + ' failed: ' + tbWhy(r));
    return r;
  };
  openSheet(x.name, [
    h('p', { class: 'lead' }, x.description),
    h('div', { class: 'row tags' }, h('span', { class: 'tag' }, x.kind), h('span', { class: 'tag' }, 'v' + x.version), h('span', { class: 'tag' }, x.status),
      x.validation ? h('span', { class: 'tag ' + (x.validation.ok ? 'ok' : 'bad') }, x.validation.ok ? 'valid' : 'invalid') : null,
      x.test ? h('span', { class: 'tag ' + (x.test.ok ? 'ok' : 'bad') }, x.test.ok ? 'test passed v' + x.test.version : 'test failed') : null),
    sw('Enabled', x.status === 'registered' ? 'Offered to ChatGPT and MCP clients' : 'Validate, test and register first', () => x.enabled, (v) => { act({ tool: v ? 'tool_enable' : 'tool_disable' }).then(() => toolDetail(name)); }),
    sw('Ask before every run', null, () => !!x.approveEachRun, (v) => { x.approveEachRun = v; save(); }),
    h('div', { class: 'group-title' }, 'Permissions — tools it may call'),
    h('div', { class: 'perm-grid' }, ...builtin.map((n) => h('label', { class: 'perm' }, h('input', { type: 'checkbox', checked: (x.perms || []).includes(n) || null,
      onchange: (e) => { const perms = new Set(x.perms); e.target.checked ? perms.add(n) : perms.delete(n); act({ tool: 'tool_edit', permissions: [...perms], note: 'permissions changed by you' }).then(() => toolDetail(name)); } }), n))),
    h('div', { class: 'group-title' }, x.kind === 'workflow' ? 'Steps (JSON)' : 'Source (JavaScript, async function body)'), src,
    h('div', { class: 'group-title' }, 'Input schema'), schema,
    h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill primary', onclick: async () => {
        const impl = x.kind === 'workflow' ? J(src.value) : src.value, inp = J(schema.value);
        if (x.kind === 'workflow' && !Array.isArray(impl)) return toast('Steps must be a JSON array');
        if (inp.ok === false) return toast('Schema is not valid JSON');
        await act(Object.assign({ tool: 'tool_edit', input_schema: inp, note: 'edited by you' }, x.kind === 'workflow' ? { steps: impl } : { code: impl })); toolDetail(name);
      } }, ic('floppy-disk'), 'Save as new version'),
      h('button', { class: 'btn-pill', onclick: () => act({ tool: 'tool_validate' }).then(() => toolDetail(name)) }, ic('check-circle'), 'Validate')),
    h('div', { class: 'group-title' }, 'Test'),
    h('label', { class: 'field' }, 'Arguments (JSON)', testArgs),
    h('div', { class: 'ureq-actions' },
      h('button', { class: 'btn-pill', onclick: async () => { const a = J(testArgs.value); if (a.ok === false && a.error === 'bad json') return toast('Arguments are not valid JSON'); if (x.perms.some((p) => !TB_READONLY.has(p))) { closeSheet(); S.current = chat.id; render(); toast('Testing ' + x.name + ' — approve its steps in this chat'); const r = await act({ tool: 'tool_test', args: a }); toast(r.ok ? 'Test passed' : 'Test failed: ' + tbWhy(r)); return; } await act({ tool: 'tool_test', args: a }); } }, ic('play'), 'Run test'),
      h('button', { class: 'btn-pill', onclick: () => act({ tool: 'tool_register' }).then(() => toolDetail(name)) }, ic('seal-check'), 'Register'),
      h('button', { class: 'btn-pill', onclick: async () => { const r = await act({ tool: 'tool_export' }); if (r.ok) { Native.copy(JSON.stringify(r.json, null, 2)); toast('Exported and copied'); } } }, ic('export'), 'Export')),
    (show(), out),
    (x.versions || []).length ? h('div', { class: 'group-title' }, 'Versions') : null,
    ...(x.versions || []).map((v) => h('div', { class: 'setting' }, h('span', { class: 't' }, 'v' + v.version + ' · ' + v.status, h('small', {}, (v.note || '') + ' · ' + new Date(v.updated || 0).toLocaleString())),
      h('button', { class: 'btn-pill', onclick: () => act({ tool: 'tool_rollback', version: v.version }).then(() => toolDetail(name)) }, 'Restore'))),
    h('div', { class: 'group-title' }, logs.length ? 'Recent runs' : 'No runs yet'),
    ...logs.map((l) => h('details', { class: 'log-row' }, h('summary', {}, h('span', { class: 'dot' + (l.ok ? ' on' : ' bad') }), (l.mode === 'test' ? 'Test' : 'Run') + ' v' + l.version + ' · ' + l.ms + ' ms · ' + new Date(l.t).toLocaleTimeString()),
      h('pre', { class: 'tool-call' }, 'args: ' + l.args + '\n' + (l.ok ? 'output: ' + l.output : 'error: ' + l.error) + '\ncalls: ' + (l.calls || []).map((c) => c.tool + (c.ok ? '' : '✗')).join(', ')))),
    h('div', { class: 'ureq-actions', style: 'margin-top:14px' },
      h('button', { class: 'btn-pill', onclick: toolManager }, ic('arrow-left'), 'All tools'),
      h('button', { class: 'btn-pill danger', onclick: async () => { const r = await act({ tool: 'tool_delete' }); if (r.ok) toolManager(); } }, ic('trash'), 'Delete')),
  ], true);
}

// ---- startup
applyTheme();
if (S.settings.persistent) Native.persistent(true);
if (S.settings.mcp && S.settings.mcp.on) mcpStart(true);
setInterval(checkinTick, 60000);

// ---- Termux: RUN_COMMAND permission + allow-external-apps
// Both are needed: Chat Fusion must hold Termux's RUN_COMMAND permission, and Termux itself must
// have allow-external-apps=true or it ignores the request.
async function termuxAllow() {
  const pkg = Native.packageName ? Native.packageName() : 'io.chatfusion.mobile';
  if (shizukuReady()) {
    const r = await nativeAsync('shizukuExec', 'pm grant ' + pkg + ' com.termux.permission.RUN_COMMAND', 20);
    if (r.ok) return { ok: true, via: 'Shizuku' };
  }
  const r = J(Native.termuxPermission());
  return r.ok ? { ok: true, asked: r.asked, granted: r.granted } : r;
}
function termuxSheet() {
  const tx = J(Native.termuxStatus ? Native.termuxStatus() : '{}');
  const out = h('div');
  const say = (ok, t) => out.replaceChildren(h('p', { class: ok ? 'fine lead' : 'warn' }, t));
  openSheet('Termux', [
    h('p', { class: 'lead' }, 'Termux runs the Cloudflare tunnel that gives ChatGPT a public address for the MCP server. Two switches are needed, one in each app.'),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '1'), h('div', {}, h('h3', {}, 'Install Termux'),
      h('p', {}, tx.installed ? 'Installed.' : 'Install Termux from F-Droid or its GitHub releases. The old Play Store build can\'t take commands from other apps.'))),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '2'), h('div', {}, h('h3', {}, 'Let Termux accept commands'),
      h('p', {}, 'Open Termux, paste this and press enter (once):'),
      codeBlock("mkdir -p ~/.termux && echo 'allow-external-apps=true' >> ~/.termux/termux.properties && termux-reload-settings", 'bash'),
      h('div', { class: 'row' }, h('button', { class: 'btn-pill', disabled: !tx.installed || null, onclick: () => { Native.copy("mkdir -p ~/.termux && echo 'allow-external-apps=true' >> ~/.termux/termux.properties && termux-reload-settings"); const r = J(Native.openPackage ? Native.openPackage('com.termux') : '{}'); toast(r.ok ? 'Copied — paste it in Termux' : (r.error || 'Could not open Termux')); } }, ic('terminal'), 'Copy and open Termux')))),
    h('div', { class: 'step' }, h('span', { class: 'step-mark' }, '3'), h('div', {}, h('h3', {}, 'Allow Chat Fusion to use it'),
      h('p', {}, tx.permission ? 'Allowed.' : shizukuReady() ? 'Shizuku is connected, so this is one tap.' : 'If no dialog appears, App info opens: Permissions → Additional permissions → Run commands in Termux environment → Allow.'),
      tx.permission ? null : h('div', { class: 'row' }, h('button', { class: 'btn-pill primary', disabled: !tx.installed || null, onclick: async () => {
        const r = await termuxAllow();
        if (!r.ok) return say(false, r.error || 'Failed');
        if (r.via || r.granted) { say(true, 'Allowed' + (r.via ? ' with Shizuku.' : '.')); setTimeout(termuxSheet, 700); }
        else say(true, 'Asked Android…');
      } }, ic('shield-check'), 'Allow')))),
    out,
    h('p', { class: 'fine lead' }, 'Then start the tunnel from Settings → MCP server.'),
  ]);
}

// ---- one place for every permission
function permissionsSheet() {
  refreshPhone();
  const st = J(Native.permStatus ? Native.permStatus() : '{}'), z = shizukuState(), tx = J(Native.termuxStatus ? Native.termuxStatus() : '{}');
  const pkg = Native.packageName ? Native.packageName() : 'io.chatfusion.mobile';
  const out = h('div');
  const row = (icon, title, sub, on, action, label) => h('div', { class: 'setting perm-row' }, ic(icon),
    h('span', { class: 't' }, title, h('small', {}, sub)),
    on ? h('span', { class: 'tag ok' }, 'on') : h('button', { class: 'btn-pill', onclick: action }, label || 'Allow'));
  openSheet('Permissions', [
    h('p', { class: 'lead' }, 'Everything Chat Fusion can use, in one place. Android keeps some of these outside the normal App permissions page (Accessibility, All files access, Battery), so they are listed here with a button that opens the right screen.'),
    row('device-mobile', 'Phone control', 'Accessibility service: see the screen, tap, type', ui.phone.enabled, () => Native.openAccessibilitySettings(), 'Open'),
    row('microphone', 'Microphone', 'Voice input and live voice', st.mic, () => Native.permRequest('mic')),
    row('bell', 'Notifications', 'Finished tasks, approvals, check-ins', st.notifications, () => Native.permRequest('notifications')),
    row('folder-open', 'All files access', 'phone_files on /sdcard (special app access)', st.files, () => Native.sdGrant(), 'Open'),
    row('battery-charging', 'Unrestricted battery', 'Keeps persistent mode, MCP and check-ins alive', st.battery, () => Native.permRequest('battery')),
    row('terminal', 'Shizuku', z.granted ? 'Connected as ' + z.as : z.running ? 'Running — needs permission' : z.installed ? 'Installed, not running' : 'Not installed', z.granted, () => shizukuSheet(), 'Set up'),
    row('globe', 'Termux commands', 'Starts the public tunnel for ChatGPT', st.termux, () => termuxSheet(), tx.installed ? 'Set up' : 'Not installed'),
    h('p', { class: 'fine lead', style: 'margin-top:8px' }, 'Local network ("Nearby devices" on Samsung) is granted automatically — it lets MCP clients on your Wi-Fi reach the phone.'),
    z.granted ? h('div', { class: 'group-title' }, 'Shizuku is connected') : null,
    z.granted ? h('button', { class: 'btn-pill primary', onclick: async () => {
      const a11y = pkg + '/' + pkg + '.PhoneControlService';
      const cmd = [
        'pm grant ' + pkg + ' android.permission.RECORD_AUDIO',
        'pm grant ' + pkg + ' android.permission.POST_NOTIFICATIONS 2>/dev/null',
        'appops set ' + pkg + ' MANAGE_EXTERNAL_STORAGE allow',
        'pm grant ' + pkg + ' com.termux.permission.RUN_COMMAND 2>/dev/null',
        'appops set ' + pkg + ' RUN_ANY_IN_BACKGROUND allow',
        'dumpsys deviceidle whitelist +' + pkg + ' >/dev/null',
        "cur=$(settings get secure enabled_accessibility_services); case \"$cur\" in *" + a11y + "*) ;; null|'') settings put secure enabled_accessibility_services " + a11y + " ;; *) settings put secure enabled_accessibility_services \"$cur:" + a11y + "\" ;; esac",
        'settings put secure accessibility_enabled 1',
        'echo done'].join('; ');
      out.replaceChildren(h('p', { class: 'fine lead' }, 'Granting…'));
      const r = await nativeAsync('shizukuExec', cmd, 30);
      out.replaceChildren(h('p', { class: r.ok ? 'fine lead' : 'warn' }, r.ok ? 'Granted.' : (r.error || 'Failed')), r.stderr ? codeBlock(r.stderr.trim(), 'text') : null);
      setTimeout(permissionsSheet, 900);
    } }, ic('shield-check'), 'Grant everything with Shizuku') : null,
    out,
  ]);
}
