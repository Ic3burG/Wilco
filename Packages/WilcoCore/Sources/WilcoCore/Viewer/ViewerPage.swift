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
    .seg{display:inline-flex;border:1px solid var(--line);border-radius:7px;overflow:hidden;background:var(--panel)}
    .bar .seg button{border:0;border-radius:0;background:none;padding:4px 12px}
    .bar .seg button[aria-pressed=true]{background:var(--fill);color:#fff}
    .tools{display:flex;align-items:center;gap:12px;padding:8px 16px;border-bottom:1px solid var(--line);font-size:15px}
    .pills{flex:1;min-width:0;display:flex;flex-wrap:wrap;align-items:center;gap:6px;max-height:30vh;overflow-y:auto}
    .pill{display:inline-flex;align-items:center;gap:6px;flex:none;max-width:16em;padding:3px 10px;border-radius:999px;font-size:14px;white-space:nowrap;color:var(--muted);
    background:color-mix(in srgb,var(--tint) 7%,transparent);border:1px solid color-mix(in srgb,var(--tint) 30%,transparent)}
    .pill[aria-pressed=true]{color:var(--fg);background:color-mix(in srgb,var(--tint) 22%,transparent);border-color:color-mix(in srgb,var(--tint) 70%,transparent)}
    .pill span,.col-head span{overflow:hidden;text-overflow:ellipsis}
    .pill i,.col-head i{flex:none;width:7px;height:7px;border-radius:50%;background:var(--tint)}
    .bulk{flex:none;display:flex;gap:12px}.bulk .link{padding:3px 2px}
    @media (max-width:600px){.tools{flex-wrap:wrap;row-gap:6px}.pills{flex-basis:100%;flex-wrap:nowrap;overflow-x:auto;overflow-y:hidden;scrollbar-width:none}#forget{margin-left:auto}}
    .link{border:0;background:none;padding:0;color:var(--accent);font-size:14px;white-space:nowrap}.link:disabled{opacity:.5}
    .matrix{position:relative;flex:1;min-height:0;display:flex;overflow-x:auto;overflow-y:hidden;overscroll-behavior-x:contain}
    .more{position:absolute;right:12px;top:50%;transform:translateY(-50%);z-index:1;padding:8px 14px;border:0;border-radius:999px;background:var(--fill);color:#fff;font-size:15px;font-weight:600;box-shadow:0 4px 16px rgba(0,0,0,.25)}
    .col{position:relative;flex:1 0 180px;min-width:180px;display:flex;flex-direction:column;border-right:1px solid var(--line)}
    .col-head{display:flex;align-items:center;gap:8px;padding:8px 12px;font-size:15px;font-weight:600;white-space:nowrap;background:var(--panel);border-top:3px solid var(--tint);border-bottom:1px solid var(--line)}
    .col-body{flex:1;min-height:0;overflow-y:auto;overscroll-behavior:contain;padding-bottom:56px}
    .cell{padding:6px 12px;border-bottom:1px solid var(--line)}
    .cell .time{display:block;font-size:12px}.cell .text{display:block;font-size:16px}
    .down{position:absolute;right:12px;bottom:max(12px,env(safe-area-inset-bottom));width:36px;height:36px;border:0;border-radius:50%;background:var(--fill);color:#fff;font-weight:600;box-shadow:0 4px 16px rgba(0,0,0,.25)}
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
      const MAX_CHANNELS = 256;
      const STORE_KEY = "wilco.channels";
      const VIEW_KEY = "wilco.view";
      const JSON_HEADERS = { "Content-Type": "application/json" };
      // The page never leans on the browser's own stream retry: after a network
      // change a phone can stop retrying for good, so the page reopens it.
      const ME_TIMEOUT_MS = 5000;
      const OPEN_TIMEOUT_MS = 15000;
      const RETRY_MIN_MS = 2000;
      const RETRY_MAX_MS = 10000;
      const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
      // The matrix needs room for its 180 px columns; narrower screens get the list.
      const wide = window.matchMedia("(min-width: 900px)");
      const $ = (id) => document.getElementById(id);
      const lines = $("lines");
      const seen = new Set();
      // Every line on the page, oldest first, with its list row and matrix cell.
      const order = [];
      // The show's channels by id, in the show's order.
      const channels = new Map();
      const hidden = loadHidden();
      let view = loadView();
      let matrix = false;
      let listed = false;
      let moreTarget = null;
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

      // Channel ids are UUIDs. Anything else in storage is an old name-based value.
      function isUUID(value) {
        if (typeof value !== "string" || value.length !== 36) return false;
        for (let i = 0; i < 36; i += 1) {
          const c = value[i].toLowerCase();
          if (i === 8 || i === 13 || i === 18 || i === 23) { if (c !== "-") return false; }
          else if (!"0123456789abcdef".includes(c)) return false;
        }
        return true;
      }
      function loadHidden() {
        try {
          const value = JSON.parse(localStorage.getItem(STORE_KEY) || "[]");
          if (Array.isArray(value)) return new Set(value.filter(isUUID).slice(-MAX_CHANNELS).map((v) => v.toUpperCase()));
        } catch (e) {}
        return new Set();
      }
      function saveHidden() {
        try { localStorage.setItem(STORE_KEY, JSON.stringify([...hidden].filter(isUUID).slice(-MAX_CHANNELS))); } catch (e) {}
      }
      function loadView() {
        try { return localStorage.getItem(VIEW_KEY) === "list" ? "list" : "matrix"; } catch (e) { return "matrix"; }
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
      function near(el) {
        return el.scrollHeight - el.scrollTop - el.clientHeight < 40;
      }

      // One channel's pill and matrix column. The key is the channel's id, its
      // name for lines from an older show Mac that sends no list, or "other".
      function makeChannel(key, name, tint) {
        const ch = { key, name, tint, following: true, used: false };
        const pill = document.createElement("button");
        pill.type = "button";
        pill.append(document.createElement("i"), span("", ""));
        pill.addEventListener("click", () => {
          if (hidden.has(key)) hidden.delete(key); else hidden.add(key);
          saveHidden();
          applyFilter();
        });
        const head = document.createElement("div");
        head.className = "col-head";
        head.append(document.createElement("i"), span("", ""));
        const body = document.createElement("div");
        body.className = "col-body";
        body.setAttribute("role", "log");
        body.tabIndex = 0;
        const down = document.createElement("button");
        down.type = "button";
        down.className = "down";
        down.textContent = "↓";
        down.hidden = true;
        down.addEventListener("click", () => {
          ch.following = true;
          down.hidden = true;
          body.scrollTop = body.scrollHeight;
        });
        body.addEventListener("scroll", () => {
          ch.following = near(body);
          if (ch.following) down.hidden = true;
        });
        const col = document.createElement("section");
        col.append(head, body, down);
        Object.assign(ch, { pill, head, body, down, col });
        paint(ch);
        return ch;
      }
      function paint(ch) {
        const on = !hidden.has(ch.key);
        ch.pill.className = "pill t-" + ch.tint;
        ch.pill.lastChild.textContent = ch.name;
        ch.pill.setAttribute("aria-pressed", String(on));
        ch.pill.hidden = ch.key === "other" && !ch.used;
        ch.col.className = "col t-" + ch.tint;
        ch.col.hidden = !on || ch.pill.hidden;
        ch.head.lastChild.textContent = ch.name;
        ch.body.setAttribute("aria-label", ch.name);
        ch.down.setAttribute("aria-label", "New lines in " + ch.name);
      }
      const other = makeChannel("other", "Other", "gray");
      $("pills").append(other.pill);
      $("matrix").append(other.col);
      const every = () => [...channels.values(), other];
      // A line's column: its channel, or Other once the channel left the show.
      function home(cid) {
        return channels.get(cid) || other;
      }
      function addChannel(key, name, tint) {
        const ch = makeChannel(key, name, tint);
        channels.set(key, ch);
        $("pills").insertBefore(ch.pill, other.pill);
        $("matrix").insertBefore(ch.col, other.col);
        updateMore();
      }
      // The show's channel list, sent again on every reconnect. Pills and columns
      // are kept by id and only moved when out of place, so a rename, recolour or
      // reorder keeps every line, the reader's place and the focus.
      function setChannels(raw) {
        let list;
        try { list = JSON.parse(raw).channels; } catch (e) { return; }
        if (!Array.isArray(list)) return;
        const next = [];
        const ids = new Set();
        for (const item of list.slice(0, MAX_CHANNELS)) {
          if (!item || typeof item !== "object" || !isUUID(item.id)) continue;
          const id = item.id.toUpperCase();
          if (ids.has(id)) continue;
          ids.add(id);
          next.push({ id, name: bounded(item.name, 64) || "Unnamed channel", tint: tintOf(item.tint) });
        }
        const now = [...channels.values()];
        const unchanged = listed && now.length === next.length
          && next.every((c, i) => now[i].key === c.id && now[i].name === c.name && now[i].tint === c.tint);
        if (unchanged) return;
        listed = true;
        const tops = new Map(every().map((ch) => [ch, ch.body.scrollTop]));
        for (const [key, ch] of channels) if (!ids.has(key)) { ch.pill.remove(); ch.col.remove(); }
        const kept = new Map(channels);
        channels.clear();
        for (const c of next) {
          const ch = kept.get(c.id) || makeChannel(c.id, c.name, c.tint);
          ch.name = c.name;
          ch.tint = c.tint;
          channels.set(c.id, ch);
        }
        let pill = other.pill;
        let col = other.col;
        for (const ch of [...channels.values()].reverse()) {
          if (ch.pill.nextElementSibling !== pill) $("pills").insertBefore(ch.pill, pill);
          if (ch.col.nextElementSibling !== col) $("matrix").insertBefore(ch.col, col);
          pill = ch.pill;
          col = ch.col;
        }
        regroup();
        for (const [ch, top] of tops) if (!ch.following || paused) ch.body.scrollTop = top;
      }
      // Moves only the lines whose column changed, each in front of the first
      // later line already there, and colours list rows. Lines of a channel no
      // longer in the show go to Other.
      function regroup() {
        other.used = false;
        const after = new Map();
        for (let i = order.length - 1; i >= 0; i -= 1) {
          const entry = order[i];
          const ch = home(entry.cid);
          if (ch === other) other.used = true;
          entry.row.className = "row t-" + ch.tint;
          entry.label.textContent = ch === other ? entry.channel : ch.name;
          if (entry.home !== ch) {
            ch.body.insertBefore(entry.cell, after.get(ch) || null);
            entry.home = ch;
          }
          after.set(ch, entry.cell);
        }
        applyFilter();
      }
      function applyFilter() {
        for (const ch of every()) paint(ch);
        for (const entry of order) entry.row.hidden = hidden.has(entry.home.key);
        const shown = every().filter((ch) => !ch.pill.hidden);
        const none = shown.length > 0 && shown.every((ch) => hidden.has(ch.key));
        $("all-hidden").hidden = !none;
        $("empty").hidden = none || order.length > 0;
        settle();
        updateMore();
      }
      // iPadOS hides scrollbars, so columns off to the right get a marker that
      // says how many there are and scrolls to the first of them.
      function updateMore() {
        const m = $("matrix");
        let count = 0;
        let first = null;
        if (matrix && m.scrollWidth > m.clientWidth + 1) {
          const edge = m.scrollLeft + m.clientWidth + 1;
          for (const col of m.children) {
            if (col.hidden || col.offsetLeft + col.offsetWidth <= edge) continue;
            count += 1;
            first = first || col;
          }
        }
        $("more").hidden = count === 0;
        $("more").textContent = "+" + count + " more →";
        moreTarget = first;
      }
      $("more").addEventListener("click", () => {
        if (moreTarget) $("matrix").scrollTo({ left: moreTarget.offsetLeft, behavior: reduceMotion.matches ? "auto" : "smooth" });
      });
      $("matrix").addEventListener("scroll", updateMore, { passive: true });
      window.addEventListener("resize", updateMore);
      // After the layout changes, whatever follows the newest line goes back to it.
      function settle() {
        if (paused) return;
        if (!matrix) { if (following) toBottom(false); return; }
        for (const ch of every()) if (ch.following) ch.body.scrollTop = ch.body.scrollHeight;
      }
      function applyView() {
        matrix = wide.matches && view !== "list";
        $("views").hidden = !wide.matches;
        $("view-list").setAttribute("aria-pressed", String(!matrix));
        $("view-matrix").setAttribute("aria-pressed", String(matrix));
        lines.hidden = matrix;
        $("matrix").hidden = !matrix;
        if (matrix) $("jump").hidden = true;
        settle();
        updateMore();
      }
      // A narrow window shows the list but keeps the stored choice.
      function choose(next) {
        view = next;
        try { localStorage.setItem(VIEW_KEY, view); } catch (e) {}
        applyView();
      }
      $("view-list").addEventListener("click", () => choose("list"));
      $("view-matrix").addEventListener("click", () => choose("matrix"));
      if (wide.addEventListener) wide.addEventListener("change", applyView);
      else wide.addListener(applyView);
      $("all").addEventListener("click", () => { hidden.clear(); saveHidden(); applyFilter(); });
      $("none").addEventListener("click", () => { for (const ch of every()) hidden.add(ch.key); saveHidden(); applyFilter(); });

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
        order.length = 0;
        seen.clear();
        lines.replaceChildren();
        // The next stream's channel list brings the pills and columns back.
        for (const ch of channels.values()) { ch.pill.remove(); ch.col.remove(); }
        channels.clear();
        listed = false;
        other.body.replaceChildren();
        other.following = true;
        other.down.hidden = true;
        other.used = false;
        paint(other);
        $("all-hidden").hidden = true;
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
        es.addEventListener("channels", (event) => setChannels(event.data));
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
        const name = bounded(line.channel, 64) || "Unknown channel";
        // An older show Mac sends no channel id or list; its lines group by name.
        const cid = isUUID(line.channelID) ? line.channelID.toUpperCase() : "name:" + name;
        if (!listed && !channels.has(cid) && channels.size < MAX_CHANNELS) addChannel(cid, name, tintOf(line.tint));
        const ch = home(cid);
        const time = clock(line.time);
        const voice = bounded(line.voice, 8);
        const text = bounded(line.text, 4000);
        const label = span("", ch === other ? name : ch.name);
        const chan = span("chan", "");
        chan.append(label);
        if (voice) chan.append(span("voice", " · " + voice));
        const row = document.createElement("div");
        row.className = "row t-" + ch.tint;
        row.append(span("time", time), chan, span("text", text));
        row.hidden = hidden.has(ch.key);
        const cell = document.createElement("div");
        cell.className = "cell";
        cell.append(span("time", voice ? time + " · " + voice : time), span("text", text));
        const stick = following && !paused;
        const stickColumn = ch.following && !paused;
        seen.add(id);
        order.push({ id, cid, channel: name, label, row, cell, home: ch });
        lines.append(row);
        ch.body.append(cell);
        while (order.length > MAX_LINES) {
          const old = order.shift();
          seen.delete(old.id);
          old.row.remove();
          old.cell.remove();
        }
        if (ch === other && !other.used) { other.used = true; paint(other); updateMore(); }
        $("empty").hidden = true;
        if (matrix) {
          if (stickColumn) ch.body.scrollTop = ch.body.scrollHeight;
          else if (!ch.col.hidden) ch.down.hidden = false;
        } else if (stick) toBottom(false);
        else if (!row.hidden) $("jump").hidden = false;
      }

      const nearBottom = () => near(lines);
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
        for (const ch of every()) { ch.following = true; ch.down.hidden = true; }
        if (matrix) settle(); else toBottom(true);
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

      applyView();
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
        <div class="seg" id="views" role="group" aria-label="View" hidden><button type="button" id="view-list" aria-pressed="true">List</button><button type="button" id="view-matrix" aria-pressed="false">Matrix</button></div>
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
          <div class="pills" id="pills" role="group" aria-label="Channels"></div>
          <div class="bulk"><button type="button" class="link" id="all">All</button><button type="button" class="link" id="none">None</button></div>
          <button type="button" class="link" id="forget">Forget this device</button>
        </div>
        <div class="lines" id="lines" role="log" aria-live="polite" aria-label="Live transcript" tabindex="0"></div>
        <div class="matrix" id="matrix" hidden></div>
        <button type="button" class="more" id="more" hidden>+0 more →</button>
        <p class="empty muted" id="empty">Waiting for lines…</p>
        <p class="empty muted" id="all-hidden" hidden>All channels are hidden. Tap a channel above to show it.</p>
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
