// Page driver injected into each ChatGPT Web page. It exposes only synchronous functions that
// the app calls through evaluateJavascript; it never calls native code itself.
// Selectors follow the DOM evidence recorded by codex-chatgpt-web (src/chatgpt-ui) and
// chat-on-steroids (docs/chatgpt-turn-signals.md).
(function () {
  if (window.__fusion) return;
  var COMPOSER = [
    '#mobile-composer-prompt', 'textarea[data-mobile-composer-prompt]',
    'form[data-chatgpt-composer] [data-composer-markdown][contenteditable="true"][role="textbox"]',
    '[data-testid="prompt-textarea"]', '#prompt-textarea',
    '[contenteditable="true"][data-lexical-editor="true"]', '.ProseMirror[contenteditable="true"]',
    'form textarea', 'textarea[placeholder]'
  ].join(', ');
  var COMPOSER_LIST = COMPOSER.split(', ');
  var SEND = '[data-testid="send-button"], #composer-submit-button, button[data-testid*="send" i]:not([data-testid*="voice" i]), button[aria-label="Send prompt" i], button[aria-label="Send message" i], button[aria-label="Send" i], button[aria-label="Submit" i], form button[type="submit"]';
  // Stop generating, not "Stop dictation" / "Stop voice" / "Stop sharing", which are not replies.
  var STOP = '[data-testid="stop-button"], button[aria-label*="Stop" i]:not([aria-label*="dictat" i]):not([aria-label*="voice" i]):not([aria-label*="record" i]):not([aria-label*="shar" i]):not([aria-label*="listen" i])';
  var TURN = '[data-testid^="conversation-turn-"]:not([data-turn-key] *), [data-turn-id-container]';
  // The mobile web layout (2026) uses li[data-message-role] in an ol[data-conversation-transcript].
  var ASSISTANT = '[data-message-author-role="assistant"], [data-message-role="assistant"], [data-turn="assistant"]';
  var USER = '[data-message-author-role="user"], [data-message-role="user"], [data-turn="user"]';
  var COMPLETE = 'button[data-testid="copy-turn-action-button"], .turn-action-controls button';
  var MODEL_BTN = [
    'button[data-testid="model-switcher-dropdown-button"][aria-haspopup="menu"]',
    'button[data-composer-navigation-target="reasoning"][aria-haspopup="menu"]',
    'button[data-codex-intelligence-trigger="true"][aria-haspopup="menu"]',
    'button[aria-haspopup="menu"][data-tone="neutral"]'
  ].join(', ');

  var state = { sendSeq: 0, lastSend: null, modelResult: null };

  // The page keeps working while Chat Fusion is in the background (the user is in another app
  // that ChatGPT is controlling): report the page as visible and focused, swallow
  // visibilitychange, and let animation frames fall back to timers while the view is hidden.
  try {
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
    Object.defineProperty(document, 'hidden', { configurable: true, get: function () { return false; } });
    document.hasFocus = function () { return true; };
    var stopVis = function (e) { e.stopImmediatePropagation(); };
    window.addEventListener('visibilitychange', stopVis, true);
    document.addEventListener('visibilitychange', stopVis, true);
    window.addEventListener('blur', stopVis, true);
    var raf = window.requestAnimationFrame.bind(window);
    window.requestAnimationFrame = function (cb) {
      var done = false;
      var t = setTimeout(function () { if (!done) { done = true; cb(performance.now()); } }, 50);
      return raf(function (ts) { if (!done) { done = true; clearTimeout(t); cb(ts); } });
    };
  } catch (e) { /* keep going without it */ }

  function $(sel, root) { return (root || document).querySelector(sel); }
  function $all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function visible(el) { return !!el && el.getClientRects().length > 0; }
  // The first VISIBLE match in priority order (a hidden fallback textarea must not win).
  function composerEl() {
    for (var i = 0; i < COMPOSER_LIST.length; i++) {
      var v = $all(COMPOSER_LIST[i]).filter(visible)[0];
      if (v) return v;
    }
    return null;
  }
  function modelButton() {
    var b = $all(MODEL_BTN).filter(visible)[0];
    if (b) return b;
    // Newer layouts put the model/effort pill in the composer ("Instant", "Thinking", "Auto"…).
    return $all('button[aria-haspopup], [role="combobox"], form button, [data-composer-primary] button, [data-mobile-composer] button').filter(function (x) {
      return visible(x) && /^(gpt|o\d|chatgpt|auto|instant|thinking|fast|pro|luna|sol|default|\d)/i.test((x.innerText || x.getAttribute('aria-label') || '').trim());
    })[0] || null;
  }
  // React/Radix menus open on pointerdown, not on a plain click().
  function press(el) {
    var r = el.getBoundingClientRect(), o = { bubbles: true, cancelable: true, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2, button: 0, pointerType: 'touch', isPrimary: true };
    try { el.dispatchEvent(new PointerEvent('pointerdown', o)); } catch (e) {}
    el.dispatchEvent(new MouseEvent('mousedown', o));
    try { el.dispatchEvent(new PointerEvent('pointerup', o)); } catch (e) {}
    el.dispatchEvent(new MouseEvent('mouseup', o));
    el.click();
  }
  function textOf(el) {
    if (el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT')) return String(el.value || '').trim();
    return (el.innerText || el.textContent || '').trim();
  }

  function assistantMessages() {
    var a = $all(ASSISTANT).filter(function (el) { return !el.parentElement.closest(ASSISTANT); });
    if (a.length) return a;
    // Fallbacks for layouts without role attributes: turns announced as "ChatGPT said",
    // then rendered markdown blocks (user messages are plain text, not markdown).
    var said = saidTurns(/^ChatGPT said/i);
    if (said.length) return said;
    return $all('.markdown').filter(function (el) { return !el.parentElement.closest('.markdown') && !el.closest('form') && !el.closest(USER); });
  }
  // Screen-reader headings ("ChatGPT said:", "You said:") mark turns in some layouts. Climb to
  // the turn: the largest ancestor that still holds only this one heading.
  function saidHeads(re) {
    return $all('h1, h2, h3, h4, h5, h6, [class*="sr-only"]').filter(function (x) { return re.test((x.textContent || '').trim()) && (x.textContent || '').trim().length < 20; });
  }
  function saidTurns(re) {
    var all = saidHeads(/^(ChatGPT|You) said/i);
    return saidHeads(re).map(function (h) {
      var turn = h.closest('article, [data-testid^="conversation-turn-"]');
      if (turn) return turn;
      var el = h.parentElement;
      while (el && el.parentElement && el.parentElement !== document.body) {
        var n = all.filter(function (o) { return el.parentElement.contains(o); }).length;
        if (n > 1) break;
        el = el.parentElement;
      }
      return el;
    }).filter(function (el, i, arr) { return el && arr.indexOf(el) === i; });
  }
  function userMessages() {
    var u = $all(USER);
    return u.length ? u : saidTurns(/^You said/i);
  }
  var LIMIT_RE = /(you('|’)ve|you have) (hit|reached) (your|the) .{0,40}limit|usage (cap|limit)|limit (resets|will reset)|until your limit resets|upgrade to (plus|go|pro) to keep using|responses will use another model/i;
  function limitText() {
    var spots = $all('[role="alert"], [role="status"], [data-testid*="limit" i], [class*="banner" i], [class*="toast" i]').filter(visible);
    var last = assistantMessages().pop();
    if (last) spots.push(last);
    var form = (composerEl() || document.body).closest('form');
    if (form && form.parentElement) spots.push(form.parentElement);
    for (var i = 0; i < spots.length; i++) { var t = textOf(spots[i]); var m = t.match(LIMIT_RE); if (m && t.length < 4000) return t.slice(Math.max(0, m.index - 60), m.index + 160); }
    return '';
  }
  // Structure (tag names, ids, data-* attributes, classes) above the last reply, no text.
  function probe() {
    var md = $all('.markdown').pop() || $all('article').pop();
    var chain = [];
    for (var el = md; el && el !== document.body && chain.length < 9; el = el.parentElement) {
      var attrs = Array.prototype.filter.call(el.attributes, function (a) { return /^(data-|role|id$)/.test(a.name); })
        .map(function (a) { return a.name + '=' + String(a.value).slice(0, 30); });
      chain.push(el.tagName.toLowerCase() + (attrs.length ? '[' + attrs.join(' ') + ']' : '') + '.' + String(el.className || '').split(' ').slice(0, 3).join('.'));
    }
    return chain;
  }

  // Message text with code blocks put back inside ``` fences (innerText drops them).
  function codeLang(pre) {
    var c = pre.querySelector('code');
    var m = String(c ? c.className : '').match(/language-([\w+#-]+)/);
    if (m) return m[1];
    var head = pre.querySelector('div');
    var t = head ? (head.textContent || '').replace(/copy( code)?|edit/ig, '').trim() : '';
    if (/^[\w+#.-]{1,20}$/.test(t)) return t.toLowerCase();
    // Newer layouts put the label in a header beside the block: look a few levels up.
    var inner = (pre.textContent || '').length, up = pre.parentElement;
    for (var k = 0; up && k < 3; k++, up = up.parentElement) {
      var all = (up.textContent || '');
      if (all.length - inner > 60) break;
      var rest = all.replace(pre.textContent || '', '').replace(/copy( code)?|edit|run|download/ig, '').trim();
      if (/^[\w+#.-]{1,24}$/.test(rest)) return rest.toLowerCase();
    }
    return '';
  }
  var CODEBOX = 'pre, .cm-editor';
  function codeText(el) {
    var lines = $all('.cm-line', el);
    if (lines.length) return lines.map(function (l) { return l.textContent; }).join('\n');
    var c = el.querySelector('code') || el.querySelector('.cm-content') || el;
    return c.textContent || '';
  }
  // A rendered table back to markdown, so the app can draw it as a table.
  function tableMd(t) {
    var rows = $all('tr', t).map(function (tr) {
      return $all('th, td', tr).map(function (c) { return (c.innerText || c.textContent || '').replace(/\s*\n\s*/g, ' ').replace(/\|/g, '\\|').trim(); });
    }).filter(function (r) { return r.length; });
    if (!rows.length) return '';
    var n = Math.max.apply(null, rows.map(function (r) { return r.length; }));
    var line = function (r) { var x = r.slice(); while (x.length < n) x.push(''); return '| ' + x.join(' | ') + ' |'; };
    var sep = '|' + new Array(n + 1).join(' --- |');
    return [line(rows[0]), sep].concat(rows.slice(1).map(line)).join('\n');
  }

  // The rendered reply back to Markdown: headings, emphasis, links (with their targets), inline
  // code, lists, quotes, rules, code blocks and tables, so the app shows what ChatGPT showed.
  function fence(code) {
    var longest = 2, m = code.match(/`{3,}/g) || [];
    m.forEach(function (x) { longest = Math.max(longest, x.length); });
    return new Array(longest + 2).join('`');
  }
  // Screen-reader labels ("ChatGPT said:"), buttons and icons are not part of the reply.
  var SAID = /^(chatgpt|you) said:?/i;
  function skipEl(el) {
    var cls = typeof el.className === 'string' ? el.className : '';
    if (/(^|\s)sr-only(\s|$)/.test(cls) || el.getAttribute('aria-hidden') === 'true' && !el.querySelector(CODEBOX)) return true;
    if (/^(BUTTON|svg|SVG|STYLE|SCRIPT|TEMPLATE)$/.test(el.tagName)) return true;
    return /^H[1-6]$/.test(el.tagName) && SAID.test((el.textContent || '').trim());
  }
  // Wrappers (spans, custom elements) around a code block or table are blocks too.
  function holdsBlock(el) {
    return el.matches(CODEBOX) || el.tagName === 'PRE' || el.tagName === 'TABLE' || !!el.querySelector('pre, .cm-editor, table');
  }
  function inlineMd(node) {
    if (node.nodeType === 3) return node.nodeValue.replace(/\s+/g, ' ');
    if (node.nodeType !== 1) return '';
    if (skipEl(node)) return '';
    if (holdsBlock(node)) return '\n\n' + blockMd(node, 0) + '\n\n';
    var tag = node.tagName, inner = function () { var s = ''; for (var i = 0; i < node.childNodes.length; i++) s += inlineMd(node.childNodes[i]); return s; };
    if (tag === 'BR') return '\n';
    if (tag === 'STRONG' || tag === 'B') { var b = inner().trim(); return b ? '**' + b + '**' : ''; }
    if (tag === 'EM' || tag === 'I') { var e = inner().trim(); return e ? '*' + e + '*' : ''; }
    if (tag === 'CODE') { var c = node.textContent || ''; if (!c.trim()) return ''; var t = c.indexOf('`') >= 0 ? '``' : '`'; return t + c + t; }
    if (tag === 'A') { var h = node.getAttribute('href') || '', l = inner().trim() || h; return /^(https?:|mailto:)/i.test(h) ? '[' + l + '](' + h + ')' : l; }
    if (tag === 'BUTTON' || tag === 'svg' || tag === 'SVG') return '';
    return inner();
  }
  function blockMd(el, depth) {
    if (el.nodeType === 3) return el.nodeValue.trim() ? el.nodeValue : '';
    if (el.nodeType !== 1) return '';
    if (skipEl(el)) return '';
    if (el.matches && el.matches(CODEBOX)) {
      var box = el.closest('pre') || el, code = codeText(el).replace(/\n$/, ''), f = fence(code);
      return f + codeLang(box) + '\n' + code + '\n' + f;
    }
    var tag = el.tagName;
    if (tag === 'PRE') { var cb = el.querySelector(CODEBOX); if (cb) return blockMd(cb, depth); }
    if (tag === 'TABLE') return tableMd(el);
    var h = /^H([1-6])$/.exec(tag);
    if (h) return new Array(Math.min(+h[1], 4) + 1).join('#') + ' ' + inlineMd(el).trim();
    if (tag === 'P') return inlineMd(el).trim();
    if (tag === 'HR') return '---';
    if (tag === 'BLOCKQUOTE') return childrenMd(el, depth).split('\n').map(function (l) { return '> ' + l; }).join('\n');
    if (tag === 'UL' || tag === 'OL') {
      var n = +(el.getAttribute('start') || 1), pad = new Array(depth * 2 + 1).join(' ');
      return $all(':scope > li', el).map(function (li, k) {
        var own = '', sub = [];
        for (var i = 0; i < li.childNodes.length; i++) {
          var c = li.childNodes[i];
          if (c.nodeType === 1 && (c.tagName === 'UL' || c.tagName === 'OL')) sub.push(blockMd(c, depth + 1));
          else if (c.nodeType === 1 && c.tagName === 'P') own += (own ? ' ' : '') + inlineMd(c).trim();
          else if (c.nodeType === 1 && (c.matches(CODEBOX) || c.tagName === 'PRE' || c.tagName === 'TABLE')) sub.push(blockMd(c, depth + 1));
          else own += inlineMd(c);
        }
        return pad + (tag === 'OL' ? (n + k) + '. ' : '- ') + own.trim() + (sub.length ? '\n' + sub.join('\n') : '');
      }).join('\n');
    }
    return childrenMd(el, depth);
  }
  function childrenMd(el, depth) {
    var parts = [], line = '';
    for (var i = 0; i < el.childNodes.length; i++) {
      var c = el.childNodes[i];
      var block = c.nodeType === 1 && (/^(P|DIV|H[1-6]|UL|OL|PRE|TABLE|BLOCKQUOTE|HR|SECTION|ARTICLE)$/.test(c.tagName) || holdsBlock(c));
      if (block) {
        if (line.trim()) { parts.push(line.trim()); line = ''; }
        var t = blockMd(c, depth || 0);
        if (t.trim()) parts.push(t.replace(/^\n+|\n+$/g, ''));
      } else {
        line += inlineMd(c);
      }
    }
    if (line.trim()) parts.push(line.trim());
    return parts.join('\n\n');
  }
  function mdText(el) {
    try { return blockMd(el, 0); } catch (e) { return el.innerText || el.textContent || ''; }
  }

  // Leftovers of the page's code-block chrome: a language label on its own line just before an
  // unlabelled fence becomes the fence's label; "ChatGPT said:" lines go.
  function tidyReply(t) {
    return t
      .replace(/^\s*(#+\s*)?(chatgpt|you) said:?[^\n]*\n*/i, '')
      .replace(/^\s*chatgpt\s*\n+/i, '')
      .replace(/(^|\n)([a-z][\w+#.-]{0,23})[ \t]*\n+(`{3,})\n/gi, function (m, a, lang, f) { return a + f + lang.toLowerCase() + '\n'; })
      .replace(/(^|\n)([a-z][\w+#.-]{0,23})[ \t]*\n+(`{3,})([\w+#.-]+)\n/gi, function (m, a, label, f, lang) { return label.toLowerCase() === lang.toLowerCase() ? a + f + lang + '\n' : m; })
      .replace(/\n{3,}/g, '\n\n')
      .trim();
  }

  function readMessage(el) {
    if (!el) return null;
    var md = el.querySelector('[data-assistant-markdown-root], .markdown') || el;
    var text = tidyReply(mdText(md));
    var code = $all(CODEBOX, md).filter(function (b) { return !(b.tagName !== 'PRE' && b.closest('pre')); }).map(function (box) {
      return { lang: codeLang(box.closest('pre') || box), text: codeText(box) };
    });
    // Images ChatGPT made or showed in the reply (generated images are large <img>s).
    var images = $all('img', el.closest(TURN) || el).filter(function (im) {
      var w = im.naturalWidth || im.width, h = im.naturalHeight || im.height;
      return im.src && !/^data:image\/svg/.test(im.src) && w >= 160 && h >= 160 && !im.closest('form, header, nav');
    }).map(function (im) { return im.currentSrc || im.src; }).filter(function (u, i, a) { return a.indexOf(u) === i; }).slice(0, 8);
    return { text: text, code: code, images: images, id: el.getAttribute('data-message-id') || '' };
  }

  function lastSnap() {
    var m = assistantMessages().pop();
    if (!m) return { id: '', text: '' };
    var r = readMessage(m);
    return { id: r.id, text: (r.text || '').slice(0, 400) };
  }
  // Is the newest assistant message the answer to the message we sent? It must come after the
  // newest user message and differ from the message that was last before sending (ids when the
  // page has them, else the text). Counting messages is not enough: long chats unmount turns.
  function fresh(last) {
    var s = state.lastSend;
    if (!last || !s) return false;
    var u = userMessages().pop();
    if (u && !(u.compareDocumentPosition(last) & Node.DOCUMENT_POSITION_FOLLOWING)) return false;
    var id = last.getAttribute('data-message-id') || '';
    if (s.prevId) return id !== s.prevId;
    if (id && !s.prevText) return true;
    var t = (readMessage(last).text || '').slice(0, 400);
    return t !== s.prevText || userMessages().length > s.users;
  }
  // What ChatGPT shows while it reasons (the "Thinking" line and any visible summary).
  function thinkingText() {
    var turns = $all(TURN), last = turns[turns.length - 1];
    if (!last || last.querySelector(USER)) return '';
    // ChatGPT folds its reasoning under "Thinking" / "Thought for 12s": open the inline fold
    // once so the steps can be read (never a control that opens a sheet or menu).
    $all('button[aria-expanded="false"], [role="button"][aria-expanded="false"]', last).forEach(function (b) {
      if (b.getAttribute('data-fusion-opened') || b.hasAttribute('aria-haspopup') || b.closest('.markdown, form')) return;
      if (!/^(thinking|thought|reasoning|reasoned|worked)\b/i.test(textOf(b))) return;
      b.setAttribute('data-fusion-opened', '1');
      try { b.click(); } catch (e) {}
    });
    // Walk the live turn (a detached clone has no layout, so its innerText loses the line
    // breaks): every visible text outside the reply itself is the activity ChatGPT shows,
    // such as "Checking browser automation environment" or a reasoning summary.
    var EX = '.markdown, [data-assistant-markdown-root], pre, code, img, svg, button[data-testid*="copy" i], .turn-action-controls, .sr-only';
    var out = [], w = document.createTreeWalker(last, NodeFilter.SHOW_TEXT), n;
    while ((n = w.nextNode())) {
      var p = n.parentElement;
      if (!p || p.closest(EX) || !visible(p)) continue;
      var t = (n.nodeValue || '').replace(/\s+/g, ' ').trim();
      if (!t || /^(chatgpt said:?|you said:?)$/i.test(t)) continue;
      if (out.length && out[out.length - 1] === t) continue;
      out.push(t);
    }
    // Newer ChatGPT shows the reasoning in a side panel instead of inline: read it too.
    $all('[data-testid*="reasoning" i], [data-testid*="thought" i], [class*="reasoning" i], [class*="thoughts" i]').forEach(function (el) {
      if (last.contains(el) || el.closest(USER) || !visible(el)) return;
      var t = (el.innerText || '').trim();
      if (t && t.length > 3 && out.join('\n').indexOf(t) < 0) out.push(t);
    });
    return out.join('\n').slice(-8000);
  }
  function busy() {
    var s = $(STOP);
    if (s && visible(s)) return true;
    // Thinking models can show only a "Thinking…" line in the newest turn before any reply text.
    var turns = $all(TURN), last = turns[turns.length - 1];
    if (!last || last.querySelector(USER) || last.querySelector('.markdown, [data-assistant-markdown-root]')) return false;
    // Only a bare status line counts: a finished reply under a "Thinking" header is not busy.
    var t = textOf(last);
    return t.length < 60 && /^(thinking|reasoning|searching|analy[sz]ing|working)\b/i.test(t);
  }

  function setComposer(text) {
    var el = composerEl();
    if (!el) return false;
    el.focus();
    if (el.tagName === 'TEXTAREA') {
      // Real editing commands fire the beforeinput/input events every framework listens to.
      el.select();
      var done = false;
      try { done = document.execCommand('insertText', false, text); } catch (e) { done = false; }
      if (!done || el.value !== text) {
        var setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
        setter.call(el, text);
        el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      }
      state.lastSetVia = done ? 'insertText' : 'setter';
      return el.value.length > 0;
    }
    var sel = window.getSelection();
    var range = document.createRange();
    range.selectNodeContents(el);
    sel.removeAllRanges();
    sel.addRange(range);
    document.execCommand('delete', false);
    var okIns = false;
    try { okIns = document.execCommand('insertText', false, text); } catch (e) { okIns = false; }
    if (!okIns || !textOf(el)) {
      var dt = new DataTransfer();
      dt.setData('text/plain', text);
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
    }
    if (!textOf(el)) {
      // Last resort: write paragraphs; ProseMirror reads DOM changes back into its state.
      el.innerHTML = '';
      text.split('\n').forEach(function (line) { var p = document.createElement('p'); p.textContent = line; el.appendChild(p); });
      el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
    }
    state.lastSetVia = okIns ? 'insertText' : 'fallback';
    return textOf(el).length > 0;
  }

  function clickSend(seq, tries) {
    if (state.lastSend && state.lastSend.seq !== seq) return;
    var form = (composerEl() || document.body).closest('form') || document;
    var btn = $all(SEND, form).filter(visible)[0] || $all(SEND).filter(visible)[0];
    if (btn && !btn.disabled && btn.getAttribute('aria-disabled') !== 'true') {
      press(btn);
      state.lastSend.status = 'sent';
      state.lastSend.sentAt = Date.now();
      state.lastSend.clicks = (state.lastSend.clicks || 0) + 1;
      // Check that it really went: the box empties or a new message appears. Otherwise retry.
      var users = userMessages().length, asst = assistantMessages().length;
      setTimeout(function () {
        if (state.lastSend.seq !== seq) return;
        var e2 = composerEl();
        var gone = !e2 || !textOf(e2) || userMessages().length > users || assistantMessages().length > asst || busy();
        if (!gone && state.lastSend.clicks < 4) { state.lastSend.status = 'retrying'; clickSend(seq, 0); }
        else if (!gone) { state.lastSend.status = 'stuck'; state.lastSend.error = 'Send was pressed but the message stayed in the box'; }
      }, 1800);
      return;
    }
    // No usable button after ~3 s: press Enter in the editor, which ChatGPT also treats as send.
    var ed = composerEl();
    if (state.lastSend.enter && ed && !textOf(ed)) { state.lastSend.status = 'sent'; state.lastSend.sentAt = Date.now(); state.lastSend.via = 'enter'; return; }
    if ((tries === 20 || tries === 120) && ed && textOf(ed)) {
      state.lastSend.enter = true;
      ed.focus();
      ['keydown', 'keypress', 'keyup'].forEach(function (t) {
        ed.dispatchEvent(new KeyboardEvent(t, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));
      });
    }
    // Up to 45 s: attached screenshots upload before ChatGPT enables Send.
    if (tries > 300) { state.lastSend.status = 'failed'; state.lastSend.error = 'Send button never became ready'; return; }
    setTimeout(function () { clickSend(seq, tries + 1); }, 150);
  }

  function menuItems() {
    var items = $all('[role="menuitemradio"], [role="menuitem"], [role="option"], [role="radio"]').filter(visible);
    if (items.length) return items;
    // Mobile layouts open a bottom sheet/dialog of plain buttons instead of a menu.
    var dlg = $all('[role="dialog"], [role="listbox"], [role="menu"], [data-radix-popper-content-wrapper], [popover]').filter(visible).pop();
    return dlg ? $all('button, [role="button"], li, label', dlg).filter(function (b) { return visible(b) && textOf(b) && !/close|cancel/i.test(textOf(b)); }) : [];
  }
  function closeMenus() {
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
    document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
  }
  function listModels() {
    state.modelList = { status: 'running' };
    var btn = modelButton();
    if (!btn) { state.modelList = { status: 'missing', reason: 'No model picker found on this page' }; return; }
    press(btn);
    setTimeout(function () {
      var seen = {}, out = [];
      menuItems().forEach(function (i) {
        var lines = textOf(i).split('\n').map(function (x) { return x.trim(); }).filter(Boolean);
        if (!lines.length || seen[lines[0]] || lines[0].length > 40) return;
        seen[lines[0]] = 1;
        out.push({ label: lines[0], sub: lines.slice(1).join(' · ').slice(0, 80), checked: i.getAttribute('aria-checked') === 'true' || i.getAttribute('data-state') === 'checked',
          submenu: i.getAttribute('aria-haspopup') === 'menu' });
      });
      closeMenus();
      state.modelList = out.length ? { status: 'done', models: out, current: textOf(btn) } : { status: 'missing', reason: 'The picker opened but no models were readable' };
    }, 600);
  }

  function pickModel(model, effort, waited) {
    state.modelResult = { status: 'running', model: model, effort: effort };
    var btn = modelButton();
    // The picker renders after the composer; wait up to ~6 s for it.
    if (!btn && (waited || 0) < 20) { setTimeout(function () { pickModel(model, effort, (waited || 0) + 1); }, 300); return; }
    if (!btn) { state.modelResult = { status: 'skipped', reason: 'No model picker on this page' }; return; }
    var want = new RegExp(model.pattern, 'i');
    var firstLine = function (el) { return textOf(el).split('\n')[0].trim(); };
    if (!effort && want.test(firstLine(btn))) { state.modelResult = { status: 'selected', model: model.label, already: true }; return; }
    press(btn);
    var findRow = function () { return menuItems().filter(function (i) { return want.test(firstLine(i)); })[0]; };
    setTimeout(function () {
      if (!menuItems().length) press(btn); // menu did not open: try once more
    }, 600);
    setTimeout(function () {
      var row = findRow();
      if (!row) return explore(0, []);
      finish(row);
    }, 600);
    // The wanted row may sit one level down: in an effort row ("6.2 Sol · High" ▸ Instant / Low /
    // Medium / High) or a submenu ("Older models" ▸). Open each candidate in turn; for Instant, the
    // fastest effort on offer (Instant/None/Minimal/Light/Low) also counts.
    var EFFORT_END = /(instant|none|minimal|low|medium|high|xhigh|extra high|light|standard|extended|heavy|thinking)$/i;
    var FAST = /^(instant|none|minimal|no thinking|light|low)\b/i;
    var wantsInstant = /instant/i.test(model.label || '') || /instant/i.test(model.pattern || '');
    var candidates = function () {
      var items = menuItems();
      var eff = items.filter(function (i) { return EFFORT_END.test(firstLine(i).replace(/\s+/g, ' ')) && !want.test(firstLine(i)); });
      var subs = items.filter(function (i) { return eff.indexOf(i) < 0 && (i.getAttribute('aria-haspopup') === 'menu' || i.hasAttribute('data-has-submenu') || /›|▸|>$|^(older|more|other) models?/i.test(firstLine(i))); });
      return eff.concat(subs);
    };
    var tried = [];
    function explore(k, seenAll) {
      var list = candidates().filter(function (c) { return tried.indexOf(firstLine(c)) < 0; });
      if (!list.length || k > 4) {
        closeMenus();
        state.modelResult = { status: 'missing', reason: 'picker shows: ' + seenAll.concat(menuItems().map(firstLine)).filter(function (x, i, a) { return x && a.indexOf(x) === i; }).slice(0, 18).join(', ') };
        return;
      }
      var c = list[0], label = firstLine(c);
      tried.push(label);
      var before = menuItems().map(firstLine);
      press(c);
      c.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
      setTimeout(function () {
        var r2 = findRow();
        if (r2) { finish(r2, 'inside ' + label); return; }
        var now = menuItems();
        if (wantsInstant && !model.noFast) {
          var fast = now.filter(function (i) { return FAST.test(firstLine(i)) && before.indexOf(firstLine(i)) < 0; })[0];
          if (fast) { var fl = firstLine(fast); press(fast); state.modelResult = { status: 'selected', model: model.label, via: 'fastest effort "' + fl + '" in ' + label }; return; }
        }
        var seen = seenAll.concat([label + ' ▸ ' + now.map(firstLine).filter(function (x) { return before.indexOf(x) < 0; }).slice(0, 8).join(' / ')]);
        // Back to the top level for the next candidate.
        closeMenus();
        setTimeout(function () { press(modelButton() || btn); setTimeout(function () { explore(k + 1, seen); }, 650); }, 400);
      }, 650);
    }
    function finish(row, via) {
      if (row && row.querySelector && !row.matches('button, [role="menuitemradio"], [role="menuitem"], [role="option"], [role="radio"]')) row = row.querySelector('button, [role="button"]') || row;
      if (!row) {
        var seen = menuItems().map(firstLine).filter(Boolean).slice(0, 8);
        closeMenus();
        state.modelResult = { status: 'missing', reason: seen.length ? 'picker shows: ' + seen.join(', ') : 'the model menu did not open' };
        return;
      }
      press(row);
      if (!effort) { confirmPick(via || '', null); return; }
      setTimeout(function () {
        var eff = new RegExp('^' + effort + '$', 'i');
        var b2 = modelButton();
        if (b2 && !menuItems().length) press(b2);
        setTimeout(function () {
          var e = menuItems().filter(function (i) { return eff.test((i.innerText || '').split('\n')[0].trim()); })[0];
          if (e) press(e); else document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
          if (!e) { state.modelResult = { status: 'partial', model: model.label, effort: null, reason: 'Effort "' + effort + '" not offered here' }; return; }
          confirmPick(via || '', effort);
        }, 350);
      }, 350);
    }
    // Reports "selected" only once the page shows it: the picker's label names the model (and
    // effort), or, reopened, the menu marks that row as checked. Otherwise "unconfirmed".
    function confirmPick(via, eff) {
      setTimeout(function () {
        var b = modelButton();
        var label = b ? textOf(b).replace(/\s+/g, ' ') : '';
        var effOk = !eff || new RegExp(eff, 'i').test(label);
        if (b && want.test(label) && effOk) { state.modelResult = { status: 'selected', model: model.label, effort: eff, via: via, label: label }; return; }
        if (!b) { state.modelResult = { status: 'unconfirmed', model: model.label, reason: 'The model picker disappeared after choosing' }; return; }
        press(b);
        setTimeout(function () {
          var rows = menuItems();
          var checked = function (i) { return i.getAttribute('aria-checked') === 'true' || i.getAttribute('data-state') === 'checked' || !!i.querySelector('[data-state="checked"], [aria-checked="true"]'); };
          var mine = rows.filter(function (i) { return want.test(firstLine(i)) && checked(i); })[0];
          var effRow = !eff || rows.filter(function (i) { return new RegExp('^' + eff + '$', 'i').test(firstLine(i)) && checked(i); })[0];
          closeMenus();
          state.modelResult = mine && effRow
            ? { status: 'selected', model: model.label, effort: eff, via: via, label: label }
            : { status: 'unconfirmed', model: model.label, reason: 'ChatGPT shows "' + label.slice(0, 40) + '" after choosing' };
        }, 600);
      }, 500);
    }
  }

  window.__fusion = {
    status: function () {
      var msgs = assistantMessages();
      var last = msgs[msgs.length - 1];
      var composer = composerEl();
      var loginBtn = $all('button, a').filter(function (b) { return /^(log in|sign up)$/i.test((b.innerText || '').trim()); })[0];
      var modelBtn = modelButton();
      return {
        ok: true, url: location.href, title: document.title,
        composer: !!composer, signedIn: !!composer && !loginBtn,
        busy: busy(), pending: composer ? textOf(composer).length : 0, assistantCount: msgs.length, userCount: userMessages().length, fresh: fresh(last), thinking: thinkingText(),
        lastComplete: !!(last && ((last.hasAttribute('data-message-complete') && last.getAttribute('data-message-complete') !== 'false') || (last.closest(TURN) && last.closest(TURN).querySelector(COMPLETE)) || (last.parentElement && last.parentElement.parentElement && last.parentElement.parentElement.querySelector(COMPLETE)))),
        limit: limitText(),
        last: readMessage(last), model: modelBtn ? (modelBtn.innerText || '').trim() : '',
        send: state.lastSend, modelResult: state.modelResult, modelList: state.modelList
      };
    },
    // Lists file links ChatGPT made in its recent replies (sandbox files, downloads, file cards).
    files: function () {
      var out = [], seen = {};
      var msgs = document.querySelectorAll('[data-message-author-role="assistant"]');
      for (var i = Math.max(0, msgs.length - 6); i < msgs.length; i++) {
        var m = msgs[i], mid = m.getAttribute('data-message-id') || '';
        m.querySelectorAll('a[href], a[download]').forEach(function (a) {
          var h = a.getAttribute('href') || '';
          if (!h || /^#|^javascript:/i.test(h)) return;
          var name = (a.getAttribute('download') || (a.innerText || '').trim() || h.split('/').pop().split('?')[0]).slice(0, 200);
          var key = h + '|' + mid; if (seen[key]) return; seen[key] = 1;
          out.push({ name: name, href: h, message: mid, sandbox: h.indexOf('sandbox:') === 0 });
        });
      }
      return { ok: true, files: out.slice(-20) };
    },
    // Fetches a file with the page's own sign-in; a sandbox: link is resolved the way the page does.
    fetchFile: function (href, mid, cb) {
      state.files = state.files || {};
      state.files[cb] = { pending: true };
      var cid = (location.pathname.match(/\/c\/([^/?#]+)/) || [])[1] || '';
      var go = function (url, head) { return fetch(url, { credentials: 'include', headers: head || {} }); };
      var p;
      if (href.indexOf('sandbox:') === 0) {
        p = fetch('/api/auth/session', { credentials: 'include' }).then(function (r) { return r.json(); }).then(function (j) {
          var head = j && j.accessToken ? { Authorization: 'Bearer ' + j.accessToken } : {};
          return go('/backend-api/conversation/' + cid + '/interpreter/download?message_id=' + encodeURIComponent(mid) + '&sandbox_path=' + encodeURIComponent(href.slice(8)), head);
        }).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); }).then(function (j) {
          if (!j.download_url) throw new Error(j.error_message || 'no download link');
          return go(j.download_url);
        });
      } else p = go(href);
      p.then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.blob(); }).then(function (b) {
        var fr = new FileReader();
        fr.onload = function () { state.files[cb] = { ok: true, type: b.type, size: b.size, data: String(fr.result).split(',')[1] }; };
        fr.readAsDataURL(b);
      }).catch(function (e) { state.files[cb] = { ok: false, error: String(e && e.message || e) }; });
      return { ok: true };
    },
    // One 768 KB base64 slice of a fetched file; the last slice frees it.
    takeFile: function (cb, i) {
      var f = state.files && state.files[cb];
      if (!f) return { ok: false, error: 'unknown file' };
      if (f.pending || !f.ok) return f;
      var n = 786432, part = f.data.slice(i * n, (i + 1) * n), last = (i + 1) * n >= f.data.length;
      if (last) delete state.files[cb];
      return { ok: true, type: f.type, size: f.size, part: part, last: last };
    },
    // Fetches an image the page shows (with its own sign-in) as base64, for saving.
    fetchImage: function (url, cb) {
      fetch(url, { credentials: 'include' }).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.blob(); }).then(function (b) {
        var fr = new FileReader();
        fr.onload = function () { state.images = state.images || {}; state.images[cb] = { ok: true, type: b.type, data: String(fr.result).split(',')[1] }; };
        fr.readAsDataURL(b);
      }).catch(function (e) { state.images = state.images || {}; state.images[cb] = { ok: false, error: String(e && e.message || e) }; });
      return { ok: true };
    },
    takeImage: function (cb) { var r = state.images && state.images[cb]; if (r) delete state.images[cb]; return r || { ok: false, pending: true }; },
    listModels: function () { setTimeout(listModels, 0); return { ok: true }; },
    debug: function () {
      var ed = composerEl();
      var sends = $all(SEND);
      return { ok: true, url: location.href, visibility: document.visibilityState, focus: document.hasFocus(),
        size: [innerWidth, innerHeight], composer: ed ? (ed.tagName + (ed.id ? '#' + ed.id : '') + ' "' + textOf(ed).slice(0, 40) + '"') : 'none',
        composerHits: COMPOSER_LIST.map(function (q) { return q + ' → ' + $all(q).length + '/' + $all(q).filter(visible).length; }),
        sendButtons: sends.map(function (b) { return (b.getAttribute('data-testid') || b.id || b.getAttribute('aria-label') || 'button') + (b.disabled ? ' disabled' : '') + (visible(b) ? '' : ' hidden'); }),
        stop: busy(), limit: limitText().slice(0, 80), probe: probe(), markdown: $all('.markdown').length, roleAssistant: $all('[data-message-author-role="assistant"]').length, articles: $all('article').length, assistant: assistantMessages().length, user: userMessages().length, turns: $all(TURN).length,
        modelButton: (function (b) { return b ? textOf(b) || b.getAttribute('aria-label') : 'none'; })(modelButton()),
        lastSend: state.lastSend, setVia: state.lastSetVia || '' };
    },
    send: function (text) {
      if (busy()) return { ok: false, error: 'ChatGPT is still answering' };
      if (!setComposer(text)) return { ok: false, error: 'ChatGPT composer not found — sign in first' };
      var seq = ++state.sendSeq, snap = lastSnap();
      state.lastSend = { seq: seq, status: 'queued', baseline: assistantMessages().length, users: userMessages().length, prevId: snap.id, prevText: snap.text };
      setTimeout(function () { clickSend(seq, 0); }, 150);
      return { ok: true, seq: seq, baseline: state.lastSend.baseline, users: state.lastSend.users };
    },
    // Second chance for a message that did not go out. Never re-sends if a new user message
    // already appeared (usersBefore), so a slow page can't cause a duplicate.
    resend: function (text, usersBefore) {
      if (busy()) return { ok: true, skipped: 'busy' };
      if (userMessages().length > usersBefore) return { ok: true, skipped: 'already sent' };
      // An empty box after Send only proves the message went when user messages can't be
      // counted on this layout; where they can, no new one means it never went, so type it again.
      var countable = usersBefore > 0 || userMessages().length > 0;
      if (!countable && state.lastSend && state.lastSend.status === 'sent' && !textOf(composerEl() || document.createElement('i')).trim()) return { ok: true, skipped: 'already sent' };
      var ed = composerEl();
      if (!ed) return { ok: false, error: 'composer not found' };
      var have = textOf(ed).trim();
      var want = String(text).trim();
      if (!have || have.slice(0, 40) !== want.slice(0, 40)) { if (!setComposer(text)) return { ok: false, error: 'could not type into ChatGPT' }; }
      var seq = ++state.sendSeq;
      var prev = state.lastSend || {};
      state.lastSend = { seq: seq, status: 'queued', baseline: assistantMessages().length, users: usersBefore, resend: true, prevId: prev.prevId || '', prevText: prev.prevText || '' };
      setTimeout(function () { clickSend(seq, 0); }, 250);
      return { ok: true, seq: seq, retyped: !have };
    },
    stop: function () {
      // Cancel a send that has not gone out yet: its pending clicks and retries check the
      // sequence number, so bumping it stops them; the typed text is cleared from the box.
      var pending = state.lastSend && /^(queued|retrying)$/.test(state.lastSend.status);
      if (pending) {
        state.sendSeq++;
        state.lastSend.status = 'cancelled';
        state.lastSend.seq = -1;
        var ed = composerEl();
        if (ed) { try { ed.focus(); document.execCommand('selectAll'); document.execCommand('delete'); } catch (e) {} }
      }
      var s = $(STOP);
      if (s) s.click();
      return { ok: !!s || pending, cancelledSend: !!pending };
    },
    selectModel: function (model, effort) {
      setTimeout(function () { pickModel(model, effort); }, 0);
      return { ok: true };
    },
    attach: function (files) {
      var list = (files || []).map(function (f) {
        var bin = atob(f.data), buf = new Uint8Array(bin.length);
        for (var i = 0; i < bin.length; i++) buf[i] = bin.charCodeAt(i);
        return new File([buf], f.name, { type: f.type });
      });
      if (!list.length) return { ok: true, attached: 0 };
      var dt = new DataTransfer();
      list.forEach(function (f) { dt.items.add(f); });
      var form = (composerEl() || document.body).closest('form');
      var input = (form && form.querySelector('input[type="file"]')) || $('input[type="file"][multiple]') || $('input[type="file"]');
      if (input) {
        input.files = dt.files;
        input.dispatchEvent(new Event('change', { bubbles: true }));
        return { ok: true, attached: list.length, via: 'input' };
      }
      var el = composerEl();
      if (!el) return { ok: false, error: 'composer not found' };
      el.focus();
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
      return { ok: true, attached: list.length, via: 'paste' };
    },
    smoke: function () {
      var st = this.status();
      return { ok: true, signedIn: st.signedIn, composer: st.composer, sendButton: !!$(SEND),
        modelPicker: !!modelButton(), url: st.url };
    }
  };
})();
