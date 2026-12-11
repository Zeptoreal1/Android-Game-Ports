(() => {
  const call = (path, args) => fetch("http://127.0.0.1:" + window.__BRIDGE_PORT + "/call", {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ path, args }),
  }).then((r) => r.json()).then((r) => (r.ok ? r.value : Promise.reject(new Error(r.error))));
  const proxy = (path) => new Proxy(function () {}, {
    get: (t, k) => (k === "then" || typeof k !== "string" ? undefined : proxy(path ? path + "." + k : k)),
    apply: (t, s, args) => call(path, args.map((a) => (a === undefined ? null : a))),
  });
  window.pywebview = { api: proxy(""), platform: "preview" };
})();
