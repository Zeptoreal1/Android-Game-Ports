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
  var SEND = '[data-testid="send-button"], form button[type="submit"]';
  var STOP = '[data-testid="stop-button"], button[aria-label*="Stop" i]';
  var TURN = '[data-testid^="conversation-turn-"]:not([data-turn-key] *), [data-turn-id-container]';
  var ASSISTANT = '[data-message-author-role="assistant"]';
  var USER = '[data-message-author-role="user"]';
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
    var el = $(COMPOSER);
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
    if (!document.execCommand('insertText', false, text)) {
      var dt = new DataTransfer();
      dt.setData('text/plain', text);
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
    }
    return (el.innerText || '').trim().length > 0;
  }

  function clickSend(seq, tries) {
    if (state.lastSend && state.lastSend.seq !== seq) return;
    var form = ($(COMPOSER) || document.body).closest('form') || document;
    var btn = $(SEND, form);
    if (btn && !btn.disabled && btn.getAttribute('aria-disabled') !== 'true') {
      btn.click();
      state.lastSend.status = 'sent';
      state.lastSend.sentAt = Date.now();
      return;
    }
    // Up to 45 s: attached screenshots upload before ChatGPT enables Send.
    if (tries > 300) { state.lastSend.status = 'failed'; state.lastSend.error = 'Send button never became ready'; return; }
    setTimeout(function () { clickSend(seq, tries + 1); }, 150);
  }

  function menuItems() {
    return $all('[role="menuitemradio"], [role="menuitem"]').filter(visible);
  }

  function pickModel(model, effort) {
    state.modelResult = { status: 'running', model: model, effort: effort };
    var btn = $(MODEL_BTN);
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
        var b2 = $(MODEL_BTN);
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
      var composer = $(COMPOSER);
      var loginBtn = $all('button, a').filter(function (b) { return /^(log in|sign up)$/i.test((b.innerText || '').trim()); })[0];
      var modelBtn = $(MODEL_BTN);
      return {
        ok: true, url: location.href, title: document.title,
        composer: !!composer, signedIn: !!composer && !loginBtn,
        busy: busy(), assistantCount: msgs.length, userCount: $all(USER).length,
        lastComplete: !!(last && last.closest(TURN) && last.closest(TURN).querySelector(COMPLETE)),
        last: readMessage(last), model: modelBtn ? (modelBtn.innerText || '').trim() : '',
        send: state.lastSend, modelResult: state.modelResult
      };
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
      var form = ($(COMPOSER) || document.body).closest('form');
      var input = (form && form.querySelector('input[type="file"]')) || $('input[type="file"][multiple]') || $('input[type="file"]');
      if (input) {
        input.files = dt.files;
        input.dispatchEvent(new Event('change', { bubbles: true }));
        return { ok: true, attached: list.length, via: 'input' };
      }
      var el = $(COMPOSER);
      if (!el) return { ok: false, error: 'composer not found' };
      el.focus();
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
      return { ok: true, attached: list.length, via: 'paste' };
    },
    smoke: function () {
      var st = this.status();
      return { ok: true, signedIn: st.signedIn, composer: st.composer, sendButton: !!$(SEND),
        modelPicker: !!$(MODEL_BTN), url: st.url };
    }
  };
})();
