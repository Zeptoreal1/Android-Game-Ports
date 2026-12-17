// Page driver injected into each ChatGPT Web page. It exposes only synchronous functions that
// the app calls through evaluateJavascript; it never calls native code itself.
// Selectors follow the DOM evidence recorded by codex-chatgpt-web (src/chatgpt-ui) and
// chat-on-steroids (docs/chatgpt-turn-signals.md).
(function () {
  if (window.__fusion) return;
  var COMPOSER = [
    'form[data-chatgpt-composer] [data-composer-markdown][contenteditable="true"][role="textbox"]',
    '[data-testid="prompt-textarea"]', '#prompt-textarea',
    '[contenteditable="true"][data-lexical-editor="true"]', '.ProseMirror[contenteditable="true"]',
    'form textarea', 'textarea[placeholder]'
  ].join(', ');
  var COMPOSER_LIST = COMPOSER.split(', ');
  var SEND = '[data-testid="send-button"], #composer-submit-button, button[aria-label="Send prompt" i], button[aria-label="Send message" i], form button[type="submit"]';
  var STOP = '[data-testid="stop-button"], button[aria-label*="Stop" i]';
  var TURN = '[data-testid^="conversation-turn-"]:not([data-turn-key] *), [data-turn-id-container]';
  var ASSISTANT = '[data-message-author-role="assistant"], [data-turn="assistant"]';
  var USER = '[data-message-author-role="user"], [data-turn="user"]';
  var COMPLETE = 'button[data-testid="copy-turn-action-button"], .turn-action-controls button';
  var MODEL_BTN = [
    'button[data-testid="model-switcher-dropdown-button"][aria-haspopup="menu"]',
    'button[data-composer-navigation-target="reasoning"][aria-haspopup="menu"]',
    'button[data-codex-intelligence-trigger="true"][aria-haspopup="menu"]',
    'button[aria-haspopup="menu"][data-tone="neutral"]'
  ].join(', ');

  var state = { sendSeq: 0, lastSend: null, modelResult: null };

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
    return $all('button[aria-haspopup], [role="combobox"]').filter(function (x) {
      return visible(x) && /^(gpt|o\d|chatgpt|auto|instant|thinking|fast|pro|luna|sol|default|\d)/i.test((x.innerText || x.getAttribute('aria-label') || '').trim());
    })[0] || null;
  }
  function textOf(el) { return (el.innerText || el.textContent || '').trim(); }

  function assistantMessages() {
    return $all(ASSISTANT).filter(function (el) { return !el.parentElement.closest(ASSISTANT); });
  }

  function readMessage(el) {
    if (!el) return null;
    var md = el.querySelector('.markdown') || el;
    var code = $all('pre', md).map(function (pre) {
      var c = pre.querySelector('code');
      var cls = c ? String(c.className || '') : '';
      var lang = (cls.match(/language-([\w-]+)/) || [])[1] || '';
      return { lang: lang, text: (c || pre).textContent };
    });
    return { text: md.innerText, code: code, id: el.getAttribute('data-message-id') || '' };
  }

  function busy() {
    var s = $(STOP);
    return !!(s && visible(s));
  }

  function setComposer(text) {
    var el = composerEl();
    if (!el) return false;
    el.focus();
    if (el.tagName === 'TEXTAREA') {
      var setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
      setter.call(el, text);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return true;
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
      btn.click();
      state.lastSend.status = 'sent';
      state.lastSend.sentAt = Date.now();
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
    var items = $all('[role="menuitemradio"], [role="menuitem"], [role="option"]').filter(visible);
    if (items.length) return items;
    // Mobile layouts open a bottom sheet/dialog of plain buttons instead of a menu.
    var dlg = $all('[role="dialog"], [data-radix-popper-content-wrapper]').filter(visible).pop();
    return dlg ? $all('button, [role="button"]', dlg).filter(function (b) { return visible(b) && textOf(b) && !/close|cancel/i.test(textOf(b)); }) : [];
  }
  function closeMenus() {
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
    document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true }));
  }
  function listModels() {
    state.modelList = { status: 'running' };
    var btn = modelButton();
    if (!btn) { state.modelList = { status: 'missing', reason: 'No model picker found on this page' }; return; }
    btn.click();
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

  function pickModel(model, effort) {
    state.modelResult = { status: 'running', model: model, effort: effort };
    var btn = modelButton();
    if (!btn) { state.modelResult = { status: 'skipped', reason: 'No model picker on this page' }; return; }
    btn.click();
    setTimeout(function () {
      var want = new RegExp(model.pattern, 'i');
      var row = menuItems().filter(function (i) { return want.test((i.innerText || '').split('\n')[0].trim()); })[0];
      if (!row) {
        document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
        state.modelResult = { status: 'missing', reason: 'No "' + model.label + '" row in this account\'s picker' };
        return;
      }
      row.click();
      if (!effort) { state.modelResult = { status: 'selected', model: model.label }; return; }
      setTimeout(function () {
        var eff = new RegExp('^' + effort + '$', 'i');
        var b2 = modelButton();
        if (b2 && !menuItems().length) b2.click();
        setTimeout(function () {
          var e = menuItems().filter(function (i) { return eff.test((i.innerText || '').split('\n')[0].trim()); })[0];
          if (e) e.click(); else document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
          state.modelResult = { status: e ? 'selected' : 'partial', model: model.label, effort: e ? effort : null,
            reason: e ? '' : 'Effort "' + effort + '" not offered here' };
        }, 350);
      }, 350);
    }, 350);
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
        busy: busy(), assistantCount: msgs.length, userCount: $all(USER).length,
        lastComplete: !!(last && last.closest(TURN) && last.closest(TURN).querySelector(COMPLETE)),
        last: readMessage(last), model: modelBtn ? (modelBtn.innerText || '').trim() : '',
        send: state.lastSend, modelResult: state.modelResult, modelList: state.modelList
      };
    },
    listModels: function () { setTimeout(listModels, 0); return { ok: true }; },
    debug: function () {
      var ed = composerEl();
      var sends = $all(SEND);
      return { ok: true, url: location.href, visibility: document.visibilityState, focus: document.hasFocus(),
        size: [innerWidth, innerHeight], composer: ed ? (ed.tagName + (ed.id ? '#' + ed.id : '') + ' "' + textOf(ed).slice(0, 40) + '"') : 'none',
        composerHits: COMPOSER_LIST.map(function (q) { return q + ' → ' + $all(q).length + '/' + $all(q).filter(visible).length; }),
        sendButtons: sends.map(function (b) { return (b.getAttribute('data-testid') || b.id || b.getAttribute('aria-label') || 'button') + (b.disabled ? ' disabled' : '') + (visible(b) ? '' : ' hidden'); }),
        stop: busy(), assistant: assistantMessages().length, user: $all(USER).length, turns: $all(TURN).length,
        modelButton: (function (b) { return b ? textOf(b) || b.getAttribute('aria-label') : 'none'; })(modelButton()),
        lastSend: state.lastSend, setVia: state.lastSetVia || '' };
    },
    send: function (text) {
      if (busy()) return { ok: false, error: 'ChatGPT is still answering' };
      if (!setComposer(text)) return { ok: false, error: 'ChatGPT composer not found — sign in first' };
      var seq = ++state.sendSeq;
      state.lastSend = { seq: seq, status: 'queued', baseline: assistantMessages().length };
      setTimeout(function () { clickSend(seq, 0); }, 150);
      return { ok: true, seq: seq, baseline: state.lastSend.baseline };
    },
    stop: function () {
      var s = $(STOP);
      if (s) s.click();
      return { ok: !!s };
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
