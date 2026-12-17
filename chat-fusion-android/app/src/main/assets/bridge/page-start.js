// Runs as early as possible on every ChatGPT page. Passkeys (WebAuthn) are not available to an
// app's built-in browser on Android, so instead of a failure the person cannot read, report
// "no passkey here" and show what to do. Nothing else on the page is changed.
(function () {
  if (window.__fusionShim) return;
  window.__fusionShim = true;
  function banner() {
    if (document.getElementById('fusion-passkey-note') || !document.body) return;
    var d = document.createElement('div');
    d.id = 'fusion-passkey-note';
    d.setAttribute('role', 'alert');
    d.style.cssText = 'position:fixed;left:12px;right:12px;bottom:16px;z-index:2147483647;padding:14px 16px;border-radius:14px;' +
      'background:#262725;color:#eceeeb;border:1px solid #4a3a1c;font:14px/1.45 system-ui,sans-serif;box-shadow:0 8px 30px #0008';
    d.textContent = 'Passkeys can\u2019t be used inside an app on Android. Use \u201cContinue with email\u201d (you get a code) or your password. ' +
      'Signed up with Google or a passkey? Go back to the app \u2192 Sign in \u2192 \u201cUse my computer\u2019s session\u201d.';
    d.onclick = function () { d.remove(); };
    document.body.appendChild(d);
    setTimeout(function () { d.remove(); }, 14000);
  }
  try {
    if (window.PublicKeyCredential) {
      PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable = function () { return Promise.resolve(false); };
      PublicKeyCredential.isConditionalMediationAvailable = function () { return Promise.resolve(false); };
    }
    var c = navigator.credentials;
    if (c && c.get) {
      var get = c.get.bind(c), create = c.create ? c.create.bind(c) : null;
      var refuse = function () { banner(); return Promise.reject(new DOMException('Passkeys are not available in this app', 'NotAllowedError')); };
      c.get = function (o) {
        if (o && o.publicKey) {
          if (o.mediation === 'conditional') return new Promise(function () {}); // autofill: stay quiet
          return refuse();
        }
        return get(o);
      };
      if (create) c.create = function (o) { return o && o.publicKey ? refuse() : create(o); };
    }
  } catch (e) { /* leave the page as it is */ }
})();
