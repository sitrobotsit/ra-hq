// Gives index.html the same `window.claude` API it gets inside Claude, backed by the native app.
(() => {
  const N = (m) => window.webkit.messageHandlers.native.postMessage(m);
  const db = { doc: () => ({
    set: (v) => N({ t: "save", data: JSON.stringify(v) }),
    onSnapshot: (ok, err) => {
      window.__rahqExternal = (str) => { try { const d = JSON.parse(str); ok({ exists: true, data: () => d, metadata: { fromCache: false } }); } catch (e) {} };
      N({ t: "load" }).then((s) => {
        const d = s ? JSON.parse(s) : null;
        ok({ exists: !!d, data: () => d || {}, metadata: { fromCache: false } });
      }).catch((e) => err && err(e));
    },
  }) };
  const mcp = { async callTool(server, tool, args) {
    if (server === "host:Spark" && tool === "events") return { payload: await N({ t: "events", start: args.start, end: args.end }) };
    if (tool === "list_calendars") return { payload: { calendars: await N({ t: "calendars" }) } };
    if (tool === "create_event") return { payload: await N({ t: "create", args }) };
    throw new Error("Not available in the app.");
  } };
  window.claude = { use: async (n) => (n === "db" ? db : n === "mcp" ? mcp : null) };
})();
