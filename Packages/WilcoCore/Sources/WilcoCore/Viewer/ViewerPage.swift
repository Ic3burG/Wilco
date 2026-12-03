import CryptoKit
import Foundation

/// The browser viewer: one self-contained page served at `/`. The same bytes
/// go to paired and unpaired browsers; the script asks `/me` which state to
/// show. Nothing is loaded from anywhere else, every value from the stream is
/// set with `textContent`, and the content security policy allows only the
/// script and style below (named by their hashes) and requests back to the
/// show Mac.
public enum ViewerPage {
    public static let style: String = #"""
    :root{color-scheme:light dark;--bg:#fff;--fg:#1d1d1f;--muted:#6e6e73;--line:#e3e3e8;--panel:#f5f5f7;--accent:#0068d6;--fill:#0068d6;--ok:#248a3d;--wait:#b25000;--bad:#d70015;
    --red:#ff3b30;--orange:#ff9500;--yellow:#e0b000;--green:#34c759;--teal:#30b0c7;--cyan:#32ade6;--blue:#007aff;--indigo:#5856d6;--purple:#af52de;--pink:#ff2d55;--gray:#8e8e93}
    @media (prefers-color-scheme:dark){:root{--bg:#1c1c1e;--fg:#f5f5f7;--muted:#98989d;--line:#38383a;--panel:#2c2c2e;--accent:#4a9eff;--fill:#0a6bd6;--ok:#30d158;--wait:#ff9f0a;--bad:#ff453a;
    --red:#ff453a;--orange:#ff9f0a;--yellow:#ffd60a;--green:#30d158;--teal:#40c8e0;--cyan:#64d2ff;--blue:#0a84ff;--indigo:#5e5ce6;--purple:#bf5af2;--pink:#ff375f;--gray:#98989d}}
    .t-red{--tint:var(--red)}.t-orange{--tint:var(--orange)}.t-yellow{--tint:var(--yellow)}.t-green{--tint:var(--green)}
    .t-teal{--tint:var(--teal)}.t-cyan{--tint:var(--cyan)}.t-blue{--tint:var(--blue)}.t-indigo{--tint:var(--indigo)}
    .t-purple{--tint:var(--purple)}.t-pink{--tint:var(--pink)}.t-gray{--tint:var(--gray)}
    *{box-sizing:border-box}[hidden]{display:none !important}
    html,body{margin:0;height:100%}
    body{background:var(--bg);color:var(--fg);font:16px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,system-ui,sans-serif;display:flex;flex-direction:column;height:100vh;height:100dvh;-webkit-text-size-adjust:100%}
    button{font:inherit;color:inherit;cursor:pointer}
    :focus-visible{outline:2px solid var(--accent);outline-offset:2px}
    .bar{display:flex;align-items:center;gap:12px;padding:10px 16px;padding-top:max(10px,env(safe-area-inset-top));border-bottom:1px solid var(--line)}
    h1{margin:0;font-size:17px;font-weight:600;white-space:nowrap}h1 span{font-weight:400;color:var(--muted)}
    .right{margin-left:auto;display:flex;align-items:center;gap:12px}
    .status{margin:0;display:flex;align-items:center;gap:6px;font-size:14px;color:var(--muted)}
    .status i{width:8px;height:8px;border-radius:50%;background:var(--muted)}
    .status.ok i{background:var(--ok)}.status.wait i{background:var(--wait)}.status.bad i{background:var(--bad)}
    .bar button{border:1px solid var(--line);background:var(--panel);border-radius:6px;padding:4px 12px;font-size:14px}
    main{flex:1;min-height:0;display:flex;flex-direction:column}
    .center{flex:1;overflow-y:auto;display:flex;justify-content:center;padding:32px 16px}
    .card{width:100%;max-width:380px;display:flex;flex-direction:column}
    h2{margin:0 0 6px;font-size:22px}
    .muted{color:var(--muted)}.card>p.muted{margin:0 0 16px}
    label{font-size:14px;font-weight:600;margin:8px 0 4px}
    input[type=text]{font:inherit;font-size:17px;padding:10px 12px;border:1px solid var(--line);border-radius:8px;background:var(--panel);color:var(--fg)}
    #code{font-family:ui-monospace,Menlo,Consolas,monospace;letter-spacing:.12em;text-transform:uppercase}
    .hint{margin:4px 0 8px;font-size:13px;color:var(--muted)}
    .primary{margin-top:12px;padding:11px;border:0;border-radius:8px;background:var(--fill);color:#fff;font-weight:600}
    .primary:disabled{opacity:.5;cursor:default}
    .message{min-height:1.4em;margin:12px 0 0;font-size:15px}
    #live{flex:1;min-height:0;display:flex;flex-direction:column;position:relative}
    .tools{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:8px 16px;border-bottom:1px solid var(--line);font-size:15px}
    details{position:relative}summary{cursor:pointer}
    .filter-list{position:absolute;z-index:2;min-width:220px;max-height:50vh;overflow:auto;margin-top:6px;padding:8px 12px;background:var(--bg);border:1px solid var(--line);border-radius:8px;box-shadow:0 6px 24px rgba(0,0,0,.18)}
    .filter-list label{display:flex;align-items:center;gap:8px;margin:0;padding:5px 0;font-weight:400;font-size:15px}
    .swatch{width:10px;height:10px;border-radius:3px;background:var(--tint)}
    .link{border:0;background:none;padding:0;color:var(--accent);font-size:14px}.link:disabled{opacity:.5}
    .lines{flex:1;min-height:0;overflow-y:auto;overscroll-behavior:contain;padding:4px 0 72px}
    .row{display:grid;grid-template-columns:5em 8em 1fr;gap:2px 12px;align-items:baseline;padding:7px 16px;border-bottom:1px solid var(--line)}
    .time{font-size:14px;color:var(--muted);font-variant-numeric:tabular-nums}
    .chan{font-weight:600;border-left:4px solid var(--tint,var(--gray));padding-left:8px;overflow-wrap:anywhere}
    .voice{font-weight:400;color:var(--muted)}
    .text{font-size:17px;white-space:pre-wrap;overflow-wrap:anywhere}
    .empty{position:absolute;left:0;right:0;top:40%;margin:0;text-align:center;pointer-events:none}
    .jump{position:absolute;left:50%;bottom:max(16px,env(safe-area-inset-bottom));transform:translateX(-50%);padding:8px 16px;border:0;border-radius:999px;background:var(--fill);color:#fff;font-weight:600;box-shadow:0 4px 16px rgba(0,0,0,.25)}
    @media (max-width:520px){.row{grid-template-columns:auto 1fr}.text{grid-column:1/-1}}
    """#

    public static let script: String = #"""
    "use strict";
    (() => {
      const TINTS = ["red", "orange", "yellow", "green", "teal", "cyan", "blue", "indigo", "purple", "pink", "gray"];
      const MAX_LINES = 1000;
      const STORE_KEY = "wilco.channels";
      const JSON_HEADERS = { "Content-Type": "application/json" };
      // The page never leans on the browser's own stream retry: after a network
      // change a phone can stop retrying for good, so the page reopens it.
      const ME_TIMEOUT_MS = 5000;
      const OPEN_TIMEOUT_MS = 15000;
      const RETRY_MIN_MS = 2000;
      const RETRY_MAX_MS = 10000;
      const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
      const $ = (id) => document.getElementById(id);
      const lines = $("lines");
      const seen = new Set();
      const channels = new Map();
      const hidden = loadHidden();
      let source = null;
      let connected = false;
      let checking = false;
      let pending = false;
      let retryTimer = 0;
      let openTimer = 0;
      let backoff = 0;
      let paused = false;
      let following = true;
      let jumping = false;

      function loadHidden() {
        try {
          const value = JSON.parse(localStorage.getItem(STORE_KEY) || "[]");
          if (Array.isArray(value)) return new Set(value.filter((v) => typeof v === "string").slice(0, 256));
        } catch (e) {}
        return new Set();
      }
      function saveHidden() {
        try { localStorage.setItem(STORE_KEY, JSON.stringify([...hidden])); } catch (e) {}
      }
      const bounded = (value, max) => (typeof value === "string" ? value.slice(0, max) : "");
      const tintOf = (value) => (TINTS.includes(value) ? value : "gray");
      const clock = (time) => (typeof time === "string" && time.length >= 19 ? time.slice(11, 19) : "");
      function span(className, text) {
        const el = document.createElement("span");
        el.className = className;
        el.textContent = text;
        return el;
      }

      function show(state) {
        for (const id of ["start", "pair", "live"]) $(id).hidden = id !== state;
        $("right").hidden = state !== "live";
      }
      function setStatus(kind, text) {
        $("status").className = "status " + kind;
        $("status-text").textContent = text;
      }
      // A show Mac that has dropped off the network can leave a request hanging,
      // so `/me` gives up after a few seconds; that counts as unreachable (0).
      async function me() {
        const abort = new AbortController();
        const timer = setTimeout(() => abort.abort(), ME_TIMEOUT_MS);
        try {
          return (await fetch("/me", { credentials: "same-origin", cache: "no-store", signal: abort.signal })).status;
        } catch (e) {
          return 0;
        } finally {
          clearTimeout(timer);
        }
      }

      function showPair(message) {
        stopStream();
        lines.replaceChildren();
        seen.clear();
        $("empty").hidden = false;
        $("jump").hidden = true;
        setPaused(false);
        following = true;
        jumping = false;
        show("pair");
        $("pair-message").textContent = message;
        $("pair-button").disabled = false;
      }
      function goLive() {
        show("live");
        setStatus("wait", "connecting");
        backoff = 0;
        openStream();
      }
      function stopStream() {
        clearTimeout(retryTimer);
        clearTimeout(openTimer);
        retryTimer = 0;
        openTimer = 0;
        connected = false;
        if (source) source.close();
        source = null;
      }
      function openStream() {
        stopStream();
        const es = new EventSource("/stream");
        source = es;
        es.addEventListener("open", () => {
          if (source !== es) return;
          clearTimeout(retryTimer);
          clearTimeout(openTimer);
          retryTimer = 0;
          openTimer = 0;
          backoff = 0;
          connected = true;
          setStatus("ok", "connected");
        });
        es.addEventListener("message", (event) => addLine(event.data));
        es.addEventListener("removed", () => showPair("Removed by the operator"));
        es.addEventListener("error", () => { if (source === es) lost(); });
        // A stream that never opens and never fails counts as lost too.
        openTimer = setTimeout(() => { if (source === es && !connected) lost(); }, OPEN_TIMEOUT_MS);
      }
      // Every error on the current stream ends in a check of `/me` and, unless
      // the device was unpaired, a fresh stream after a growing pause. An error
      // that arrives during a check is kept and looked at once the check ends.
      function lost() {
        connected = false;
        setStatus("wait", "reconnecting");
        if (checking) { pending = true; return; }
        recheck();
      }
      async function recheck() {
        const es = source;
        checking = true;
        pending = false;
        const status = await me();
        checking = false;
        const again = pending;
        pending = false;
        if (!source) return;
        if (status === 401) {
          showPair("This device is no longer paired. Ask the operator for a new code.");
          return;
        }
        if (source !== es || connected) {
          // The stream was replaced or opened during the check.
          if (again && !connected) recheck();
          return;
        }
        es.close();
        clearTimeout(retryTimer);
        clearTimeout(openTimer);
        openTimer = 0;
        const delay = Math.min(RETRY_MIN_MS * 2 ** backoff, RETRY_MAX_MS);
        backoff = Math.min(backoff + 1, 8);
        retryTimer = setTimeout(() => { if (source === es) openStream(); }, delay);
      }
      // A locked phone suspends the page; coming back to it, or the network
      // coming back, reconnects at once instead of waiting out the pause.
      function reconnectNow() {
        if (source && !connected) openStream();
      }
      document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") reconnectNow(); });
      window.addEventListener("online", reconnectNow);

      function addLine(raw) {
        let line;
        try { line = JSON.parse(raw); } catch (e) { return; }
        if (!line || typeof line !== "object") return;
        const id = bounded(line.id, 64);
        if (!id || seen.has(id)) return;
        const channel = bounded(line.channel, 64) || "Unknown channel";
        const tint = tintOf(line.tint);
        const voice = bounded(line.voice, 8);
        const row = document.createElement("div");
        row.className = "row t-" + tint;
        row.dataset.id = id;
        row.dataset.channel = channel;
        const name = span("chan", channel);
        if (voice) name.append(span("voice", " · " + voice));
        row.append(span("time", clock(line.time)), name, span("text", bounded(line.text, 4000)));
        row.hidden = hidden.has(channel);
        const stick = following && !paused;
        seen.add(id);
        lines.append(row);
        while (lines.childElementCount > MAX_LINES) {
          seen.delete(lines.firstElementChild.dataset.id);
          lines.firstElementChild.remove();
        }
        addChannel(channel, tint);
        $("empty").hidden = true;
        if (stick) toBottom(false);
        else if (!row.hidden) $("jump").hidden = false;
      }

      const nearBottom = () => lines.scrollHeight - lines.scrollTop - lines.clientHeight < 40;
      function toBottom(smooth) {
        lines.scrollTo({ top: lines.scrollHeight, behavior: smooth && !reduceMotion.matches ? "smooth" : "auto" });
      }
      function setPaused(value) {
        paused = value;
        $("pause").textContent = paused ? "Resume" : "Pause";
        $("pause").setAttribute("aria-pressed", String(paused));
      }
      function jump() {
        setPaused(false);
        following = true;
        jumping = true;
        $("jump").hidden = true;
        toBottom(true);
        // Already at the bottom, no scroll event comes to clear the flag.
        requestAnimationFrame(() => { if (nearBottom()) jumping = false; });
      }
      lines.addEventListener("scroll", () => {
        if (jumping) { if (nearBottom()) jumping = false; return; }
        following = nearBottom();
        if (following && !paused) $("jump").hidden = true;
      });
      // The reader scrolling by hand ends any jump still under way.
      const handScroll = () => { jumping = false; };
      lines.addEventListener("wheel", handScroll, { passive: true });
      lines.addEventListener("touchstart", handScroll, { passive: true });
      $("jump").addEventListener("click", jump);
      $("pause").addEventListener("click", () => { if (paused) jump(); else setPaused(true); });

      function addChannel(name, tint) {
        if (channels.has(name) || channels.size >= 256) return;
        const box = document.createElement("input");
        box.type = "checkbox";
        box.checked = !hidden.has(name);
        box.addEventListener("change", () => {
          if (box.checked) hidden.delete(name); else hidden.add(name);
          saveHidden();
          applyFilter();
        });
        const label = document.createElement("label");
        label.append(box, span("swatch t-" + tint, ""), span("", name));
        channels.set(name, box);
        $("filter-none").hidden = true;
        $("filter-list").append(label);
        applyFilter();
      }
      function applyFilter() {
        for (const row of lines.children) row.hidden = hidden.has(row.dataset.channel);
        let shown = 0;
        for (const name of channels.keys()) if (!hidden.has(name)) shown += 1;
        $("filter-label").textContent = shown === channels.size ? "All" : shown + " of " + channels.size;
        if (following && !paused) toBottom(false);
      }

      $("pair-form").addEventListener("submit", async (event) => {
        event.preventDefault();
        const code = $("code").value.trim();
        const name = $("name").value.trim().slice(0, 64);
        const message = $("pair-message");
        if (!code) { message.textContent = "Type the code shown on the show Mac."; $("code").focus(); return; }
        $("pair-button").disabled = true;
        message.textContent = "Waiting for the show Mac to allow this device…";
        let status = 0;
        try {
          status = (await fetch("/pair", {
            method: "POST", credentials: "same-origin", headers: JSON_HEADERS, body: JSON.stringify({ code, name }),
          })).status;
        } catch (e) {}
        $("pair-button").disabled = false;
        if (status === 204) { $("code").value = ""; message.textContent = ""; goLive(); return; }
        message.textContent = status === 403 ? "Not allowed — check the code, or ask the operator"
          : status === 429 ? "Too many tries — wait a moment and try again"
          : status === 0 ? "Can't reach the show Mac. Check the network and try again."
          : "Pairing didn't work. Try again.";
      });

      $("forget").addEventListener("click", async () => {
        if (!window.confirm("Forget this device? You will need a new code from the operator to watch again.")) return;
        $("forget").disabled = true;
        let status = 0;
        try {
          status = (await fetch("/unpair", { method: "POST", credentials: "same-origin", headers: JSON_HEADERS, body: "{}" })).status;
        } catch (e) {}
        $("forget").disabled = false;
        if (status === 204 || status === 401) showPair("This device is forgotten.");
        else setStatus("bad", "couldn't forget this device, try again");
      });

      $("name").value = bounded(navigator.userAgentData?.platform || navigator.platform || "", 64);
      me().then((status) => {
        if (status === 204) goLive();
        else if (status === 401) showPair("");
        else if (status === 0) showPair("Can't reach the show Mac. Check the network, then reload this page.");
        else $("start-message").textContent = status === 421
          ? "Open this page at the address shown on the show Mac."
          : "The show Mac is busy — reload in a moment.";
      });
    })();
    """#

    public static let html: String = #"""
    <!DOCTYPE html>
    <html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="color-scheme" content="light dark">
    <meta name="referrer" content="no-referrer">
    <title>Wilco · live</title>
    <style>\#(style)</style>
    </head><body>
    <header class="bar">
      <h1>Wilco <span>· live</span></h1>
      <div class="right" id="right" hidden>
        <p class="status wait" id="status"><i></i><span id="status-text">connecting</span></p>
        <button type="button" id="pause" aria-pressed="false">Pause</button>
      </div>
    </header>
    <main>
      <section id="start" class="center"><p class="muted" id="start-message" role="status">Connecting to the show Mac…</p></section>
      <section id="pair" class="center" hidden>
        <form id="pair-form" class="card" novalidate>
          <h2>Pair this device</h2>
          <p class="muted">Ask the operator to start pairing on the show Mac, then type the code it shows.</p>
          <label for="code">Pairing code</label>
          <input id="code" name="code" type="text" maxlength="9" autocapitalize="characters" autocomplete="off" autocorrect="off" spellcheck="false" aria-describedby="code-hint">
          <p class="hint" id="code-hint">8 characters, e.g. K7RM-2QXD</p>
          <label for="name">Device name</label>
          <input id="name" name="name" type="text" maxlength="64" autocomplete="off" autocorrect="off" spellcheck="false" aria-describedby="name-hint">
          <p class="hint" id="name-hint">The operator sees this name.</p>
          <button type="submit" class="primary" id="pair-button">Pair</button>
          <p class="message" id="pair-message" role="status" aria-live="polite"></p>
        </form>
      </section>
      <section id="live" hidden>
        <div class="tools">
          <details id="filter"><summary>Channels: <span id="filter-label">All</span></summary>
            <div class="filter-list" id="filter-list"><p class="muted" id="filter-none">No channels yet.</p></div>
          </details>
          <button type="button" class="link" id="forget">Forget this device</button>
        </div>
        <div class="lines" id="lines" role="log" aria-live="polite" aria-label="Live transcript" tabindex="0"></div>
        <p class="empty muted" id="empty">Waiting for lines…</p>
        <button type="button" class="jump" id="jump" hidden>New lines ↓</button>
      </section>
    </main>
    <script>\#(script)</script>
    </body></html>
    """#

    /// Exactly the global policy: nothing loads but the hashed script and
    /// style, requests go only back to the show Mac, and the page can't be
    /// framed or post a form anywhere.
    public static let contentSecurityPolicy: String = {
        let scriptHash = Data(SHA256.hash(data: Data(script.utf8))).base64EncodedString()
        let styleHash = Data(SHA256.hash(data: Data(style.utf8))).base64EncodedString()
        return "default-src 'none'; script-src 'sha256-\(scriptHash)'; style-src 'sha256-\(styleHash)'; "
            + "connect-src 'self'; img-src data:; form-action 'none'; frame-ancestors 'none'; base-uri 'none'"
    }()

    private static let page = ViewerHTTP.response(
        status: 200, contentType: "text/html; charset=utf-8",
        extraHeaders: [("Content-Security-Policy", contentSecurityPolicy)], body: Data(html.utf8))

    /// The whole `200` response for `GET /`.
    public static func response() -> Data { page }
}
