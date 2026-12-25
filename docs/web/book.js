/* Y Handbook & Reference — Client Runtime & ycc-web.js Bridge
 *
 * Engine loading protocol mirrors utilbox/yplayground:
 *   1. Check ?engine= same-origin/localhost override or IndexedDB cache
 *   2. Fetch https://api.github.com/repos/octo-kumo/ycc/releases/latest -> ycc-web.js
 *   3. Load it with a <script src> inside a sandboxed <iframe sandbox="allow-scripts">
 *      (release downloads have no CORS headers, so fetch() cannot read them)
 *   4. Unpack gzipped base64 compiler files via DecompressionStream("gzip")
 *   5. Compile Y -> Wasm / inspect stages via Yweb.serveCompiler in a worker,
 *      and execute via Yweb.serveProgram
 */
(function () {
  "use strict";

  const DATA = window.Y_BOOK_DATA || { version: "0.1", chapters: [], examples: [] };
  const REPO_LATEST_API = "https://api.github.com/repos/octo-kumo/ycc/releases/latest";
  const REPO_LATEST_ASSET = "https://github.com/octo-kumo/ycc/releases/latest/download/ycc-web.js";
  const PROTOCOL = 1; // of src/web/embed.js
  const OUTPUT_MAX = 1 << 20;
  const IDB_NAME = "ycc-handbook-engine";
  const IDB_STORE = "releases";

  // ── Syntax Highlighting (One Dark / One Light) ───────────────────────────

  const Y_KW = new Set([
    "let", "const", "def", "type", "if", "else", "for", "foreach", "while",
    "in", "match", "return", "break", "continue", "defer", "import", "from",
    "export", "as", "to", "region", "noalloc", "spawn", "join", "lock",
    "meta", "native", "extends", "true", "false", "none", "some"
  ]);

  const Y_TY = new Set([
    "long", "int", "float", "bool", "str", "byte", "bigint", "void",
    "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64",
    "Result", "Ok", "Err", "Box", "Shared", "Ptr", "Error"
  ]);

  function escHtml(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function highlightY(src) {
    let out = "";
    let i = 0;
    const n = src.length;
    while (i < n) {
      const ch = src[i];
      if (ch === "/" && src[i + 1] === "/") {
        let j = i + 2;
        while (j < n && src[j] !== "\n") j++;
        out += `<span class="tok-com">${escHtml(src.slice(i, j))}</span>`;
        i = j;
      } else if (ch === "/" && src[i + 1] === "*") {
        let j = i + 2;
        while (j + 1 < n && !(src[j] === "*" && src[j + 1] === "/")) j++;
        j = Math.min(n, j + 2);
        out += `<span class="tok-com">${escHtml(src.slice(i, j))}</span>`;
        i = j;
      } else if ((ch === "f" && src[i + 1] === '"') || ch === '"' || ch === "'") {
        const q = ch === "f" ? '"' : ch;
        let j = ch === "f" ? i + 2 : i + 1;
        while (j < n && src[j] !== q) {
          if (src[j] === "\\") j += 2;
          else j++;
        }
        if (j < n) j++;
        out += `<span class="tok-str">${escHtml(src.slice(i, j))}</span>`;
        i = j;
      } else if (/[0-9]/.test(ch)) {
        let j = i + 1;
        while (j < n && /[0-9a-fA-FxXoObB._n]/.test(src[j])) j++;
        out += `<span class="tok-num">${escHtml(src.slice(i, j))}</span>`;
        i = j;
      } else if (/[A-Za-z_]/.test(ch)) {
        let j = i + 1;
        while (j < n && /[A-Za-z0-9_]/.test(src[j])) j++;
        const word = src.slice(i, j);
        if (Y_KW.has(word)) out += `<span class="tok-kw">${word}</span>`;
        else if (Y_TY.has(word) || /^[A-Z][A-Za-z0-9_]*$/.test(word)) out += `<span class="tok-ty">${word}</span>`;
        else if (src[j] === "(") out += `<span class="tok-fn">${word}</span>`;
        else out += word;
        i = j;
      } else if (/[+\-*/%=!<>&|^~?:]/.test(ch)) {
        out += `<span class="tok-op">${escHtml(ch)}</span>`;
        i++;
      } else {
        out += escHtml(ch);
        i++;
      }
    }
    return out;
  }

  function highlightToml(src) {
    return src.split("\n").map((line) => {
      const mCom = line.match(/^(\s*#.*)$/);
      if (mCom) return `<span class="tok-com">${escHtml(line)}</span>`;
      const mSec = line.match(/^(\s*\[+[^\]]+\]+)(.*)$/);
      if (mSec) return `<span class="tok-ty">${escHtml(mSec[1])}</span>${escHtml(mSec[2])}`;
      const mKv = line.match(/^(\s*[A-Za-z0-9_.-]+)(\s*=\s*)(.*)$/);
      if (mKv) {
        let val = escHtml(mKv[3]);
        val = val.replace(/(&quot;|")([^"]*)(&quot;|")/g, '<span class="tok-str">"$2"</span>');
        val = val.replace(/\b(true|false)\b/g, '<span class="tok-kw">$1</span>');
        val = val.replace(/\b([0-9]+(?:\.[0-9]+)?)\b/g, '<span class="tok-num">$1</span>');
        return `<span class="tok-key">${escHtml(mKv[1])}</span><span class="tok-op">${escHtml(mKv[2])}</span>${val}`;
      }
      return escHtml(line);
    }).join("\n");
  }

  // One pass over the text, so no rule sees the markup another one made.
  const STAGE_RULES = {
    wasm: [
      ["com", /;;[^\n]*/],
      ["str", /"(?:[^"\\\n]|\\.)*"/],
      ["fn", /\$[A-Za-z0-9_.$]+/],
      ["kw", /\b(?:module|func|param|result|local|global|memory|export|import|call|if|else|loop|block|br|br_if|return)\b/],
      ["ty", /\b(?:i32|i64|f32|f64|v128|funcref)\b/],
      ["num", /\b(?:0x[0-9a-fA-F]+|[0-9]+)\b/]
    ],
    dump: [
      ["str", /"(?:[^"\\\n]|\\.)*"/],
      ["ty", /\b(?:Decl|Func|Call|Block|Leaf|Bin|Un|If|For|ForRange|Foreach|Return|Let|Const|RecLit|ArrLit|Assign|Index|Slice|Match|Region|Drop|Free|Move|Borrow|Owned|Escapes|Local)\b/],
      ["kw", /\b(?:long|int|float|bool|str|void|u8|u16|u32|u64|i32|i64|fn|region|stack|heap|gc)\b/],
      ["num", /\b(?:[0-9]+:[0-9]+|0x[0-9a-fA-F]+|[0-9]+)\b/],
      ["op", /->|=>|::|@[A-Za-z0-9_]+/]
    ]
  };

  function highlightStage(src, stage) {
    if (stage === "bytes") return escHtml(src);
    const rules = STAGE_RULES[stage === "wasm" ? "wasm" : "dump"];
    const re = new RegExp(rules.map(([, r]) => `(${r.source})`).join("|"), "g");
    let out = "", last = 0;
    for (const m of src.matchAll(re)) {
      const kind = rules[m.slice(1).findIndex((g) => g !== undefined)][0];
      out += escHtml(src.slice(last, m.index)) + `<span class="tok-${kind}">${escHtml(m[0])}</span>`;
      last = m.index + m[0].length;
    }
    return out + escHtml(src.slice(last));
  }

  function highlightCodeBlock(codeEl) {
    const cls = codeEl.className || "";
    const text = codeEl.textContent || "";
    if (cls.includes("lang-y")) codeEl.innerHTML = highlightY(text);
    else if (cls.includes("lang-toml")) codeEl.innerHTML = highlightToml(text);
    else if (cls.includes("lang-wasm")) codeEl.innerHTML = highlightStage(text, "wasm");
    else if (cls.includes("lang-tokens")) codeEl.innerHTML = highlightStage(text, "tokens");
    else if (cls.includes("lang-ast")) codeEl.innerHTML = highlightStage(text, "ast");
    else if (cls.includes("lang-types")) codeEl.innerHTML = highlightStage(text, "types");
    else if (cls.includes("lang-lifetime")) codeEl.innerHTML = highlightStage(text, "lifetime");
  }

  // ── IndexedDB Cache + ycc-web.js Release Loader ──────────────────────────

  const Engine = {
    state: "idle", // idle | loading | ready | offline
    wasm: null,
    embed: "",
    loadPromise: null,
    compilerFrame: null,
    compilerPort: null,
    waiting: new Map(),
    nextId: 1,

    setPill(state, text) {
      this.state = state;
      const pill = document.getElementById("engine-pill");
      if (!pill) return;
      pill.className = "engine-pill " + state;
      pill.textContent = text;
    },

    openDb() {
      return new Promise((resolve, reject) => {
        if (!window.indexedDB) return resolve(null);
        const req = indexedDB.open(IDB_NAME, 1);
        req.onupgradeneeded = () => {
          if (!req.result.objectStoreNames.contains(IDB_STORE)) {
            req.result.createObjectStore(IDB_STORE);
          }
        };
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => resolve(null);
      });
    },

    async idbGet(key) {
      const db = await this.openDb();
      if (!db) return null;
      return new Promise((resolve) => {
        const tx = db.transaction(IDB_STORE, "readonly");
        const req = tx.objectStore(IDB_STORE).get(key);
        req.onsuccess = () => resolve(req.result || null);
        req.onerror = () => resolve(null);
      });
    },

    async idbSet(key, val) {
      const db = await this.openDb();
      if (!db) return;
      return new Promise((resolve) => {
        const tx = db.transaction(IDB_STORE, "readwrite");
        tx.objectStore(IDB_STORE).put(val, key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => resolve();
      });
    },

    async gunzipBase64(b64) {
      const bin = atob(b64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      if (typeof DecompressionStream === "undefined") return bytes;
      const ds = new DecompressionStream("gzip");
      const stream = new Blob([bytes]).stream().pipeThrough(ds);
      const buf = await new Response(stream).arrayBuffer();
      return new Uint8Array(buf);
    },

    // GitHub sends release downloads without CORS headers, so fetch() cannot
    // read one. A <script> can load it, in a frame with an origin of its own.
    loadRelease(url) {
      return new Promise((resolve, reject) => {
        const frame = this.sandboxed(`<script>
          const say = (m) => parent.postMessage(m, "*");
          self.yccRelease = (release) => say({ release });
          onerror = (m) => say({ error: String(m) });
        </script><script src="${new URL(url, location.href).href.replace(/&/g, "&amp;")}" onerror="say({ error: 'the ycc-web.js download did not load' })"></script>`);
        const stop = () => {
          clearTimeout(timer);
          window.removeEventListener("message", onMsg);
          frame.remove();
        };
        const onMsg = (ev) => {
          if (ev.source !== frame.contentWindow) return;
          stop();
          const release = ev.data && ev.data.release;
          if (!release) reject(new Error(ev.data?.error || "invalid ycc-web.js payload"));
          else if (release.protocol !== PROTOCOL) reject(new Error(`ycc-web.js ${release.version} speaks protocol ${release.protocol}, this page knows ${PROTOCOL}`));
          else resolve(release);
        };
        const timer = setTimeout(() => { stop(); reject(new Error("the ycc-web.js download took too long")); }, 120000);
        window.addEventListener("message", onMsg);
        document.body.appendChild(frame);
      });
    },

    sandboxed(srcdoc) {
      const frame = document.createElement("iframe");
      frame.setAttribute("sandbox", "allow-scripts");
      frame.hidden = true;
      frame.srcdoc = srcdoc;
      return frame;
    },

    async findRelease(forceRefresh) {
      const customUrl = new URLSearchParams(location.search).get("engine");
      if (customUrl) {
        const url = new URL(customUrl, location.href);
        if (url.origin !== location.origin && url.hostname !== "localhost" && url.hostname !== "127.0.0.1") {
          throw new Error("?engine= override must be same-origin or localhost");
        }
        return { tag: "local", release: await this.loadRelease(url.href) };
      }

      let saved = await this.idbGet("latest");
      if (saved && saved.release?.protocol !== PROTOCOL) saved = null;
      let url = REPO_LATEST_ASSET;
      try {
        const res = await fetch(REPO_LATEST_API, {
          headers: { Accept: "application/vnd.github+json" },
          signal: AbortSignal.timeout(8000)
        });
        if (!res.ok) throw new Error(`GitHub API HTTP ${res.status}`);
        const meta = await res.json();
        if (saved && !forceRefresh && saved.tag === meta.tag_name) return saved;
        url = (meta.assets || []).find((a) => a.name === "ycc-web.js")?.browser_download_url || url;
      } catch (err) {
        // Offline or over the API's hourly limit: the saved copy will do, and
        // without one the fixed address still leads to the latest release.
        if (saved && !forceRefresh) return saved;
      }
      try {
        const release = await this.loadRelease(url);
        const packed = { tag: release.version, release };
        await this.idbSet("latest", packed);
        return packed;
      } catch (err) {
        if (saved) return saved;
        throw err;
      }
    },

    load(forceRefresh = false) {
      if (this.loadPromise && !forceRefresh) return this.loadPromise;
      const loading = (async () => {
        this.setPill("busy", "engine: loading…");
        try {
          const { tag, release } = await this.findRelease(forceRefresh);
          const [wasm, embed] = await Promise.all(
            ["ycc.wasm", "embed.js"].map((name) => this.gunzipBase64(release.files[name]))
          );
          this.wasm = wasm;
          this.embed = new TextDecoder().decode(embed);
          await this.startCompiler();
          this.setPill("ready", `engine: ${tag}`);
        } catch (err) {
          this.setPill("offline", "engine: offline");
          if (this.loadPromise === loading) this.loadPromise = null;
          throw new Error("Could not load the compiler: " + err.message);
        }
      })();
      this.loadPromise = loading;
      return loading;
    },

    // The messages below are the contract in the compiler's src/web/embed.js.

    // The compiler runs in a worker that belongs to a sandboxed frame.
    startCompiler() {
      this.compilerFrame?.remove();
      for (const done of this.waiting.values()) done({ status: 130, stdout: "", stderr: "The compiler was restarted.\n", files: {} });
      this.waiting.clear();
      return new Promise((resolve, reject) => {
        const pipe = new MessageChannel();
        const frame = this.sandboxed(`<script>onmessage = (e) => {
          const code = e.data + "\\nonmessage = (e) => Yweb.serveCompiler(e.ports[0]);";
          const worker = new Worker(URL.createObjectURL(new Blob([code], { type: "text/javascript" })));
          worker.postMessage(0, [e.ports[0]]);
        };</script>`);
        frame.onload = () => {
          frame.contentWindow.postMessage(this.embed, "*", [pipe.port2]);
          pipe.port1.postMessage({ type: "init", wasm: this.wasm });
        };
        pipe.port1.onmessage = ({ data: m }) => {
          if (m.type === "ready") resolve();
          else if (m.type === "failed") reject(new Error(m.message));
          else if (m.type === "done") {
            this.waiting.get(m.id)?.(m);
            this.waiting.delete(m.id);
          }
        };
        this.compilerFrame = frame;
        this.compilerPort = pipe.port1;
        document.body.appendChild(frame);
      });
    },

    compile(args, source, want) {
      return new Promise((resolve) => {
        const id = this.nextId++;
        const timer = setTimeout(() => {
          this.waiting.delete(id);
          this.loadPromise = this.startCompiler();
          this.loadPromise.catch(() => { this.loadPromise = null; });
          resolve({ status: 124, stdout: "", stderr: "The compiler was stopped after 30 seconds.\n", files: {} });
        }, 30000);
        this.waiting.set(id, (r) => { clearTimeout(timer); resolve(r); });
        this.compilerPort.postMessage({ type: "run", id, args, files: { "main.y": source }, want });
      });
    },

    // One run of a program, in a sandboxed frame of its own.
    execute(wasm, args) {
      return new Promise((resolve) => {
        const pipe = new MessageChannel();
        const decoders = { 1: new TextDecoder(), 2: new TextDecoder() };
        let output = "";
        const finish = (ok, note) => {
          clearTimeout(timer);
          pipe.port1.close();
          frame.remove();
          if (note) output += (output && !output.endsWith("\n") ? "\n" : "") + note;
          resolve({ ok, output });
        };
        const timer = setTimeout(() => finish(false, "Stopped after 15 seconds."), 15000);
        pipe.port1.onmessage = ({ data: m }) => {
          if (m.type === "ready") {
            if (m.problem) finish(false, m.problem);
            else pipe.port1.postMessage({ type: "start", wasm, args: ["main", ...args], files: {}, stdin: new Uint8Array(0), muted: true });
          } else if (m.type === "output") {
            output += decoders[m.fd === 2 ? 2 : 1].decode(m.data, { stream: true });
            if (output.length > OUTPUT_MAX) finish(false, "Stopped: too much output.");
            else pipe.port1.postMessage({ type: "ack", bytes: m.data.length });
          } else if (m.type === "exit") {
            const ok = m.status === 0 && !m.signal;
            finish(ok, m.message || (ok ? "" : `exit status ${m.status}`));
          }
        };
        const frame = this.sandboxed(`<!doctype html><meta charset="utf-8"><body><script>onmessage = (e) => {
          onmessage = null;
          const port = e.ports[0], code = document.createElement("script");
          code.textContent = e.data;
          document.head.append(code);
          const receive = Yweb.serveProgram(window, (m, move) => port.postMessage(m, move || []));
          port.onmessage = (e) => receive(e.data);
        };</script>`);
        frame.onload = () => frame.contentWindow.postMessage(this.embed, "*", [pipe.port2]);
        document.body.appendChild(frame);
      });
    },

    async runCode(source, opts = {}) {
      await this.load();
      const t0 = performance.now();
      const stage = opts.stage || "run";
      const flags = ["--target=web", `--gc=${opts.gc || "auto"}`, `--optimize=${opts.opt || "speed"}`];
      const build = stage === "run" || stage === "bytes";
      if (build) flags.push("--emit=wasm", "-g", "-o", "out.wasm");
      else flags.push("--warnings=none", stage === "wasm" ? "--emit=wat" : `--dump=${stage}`);

      const done = (ok, output) => ({ ok, output, ms: Math.round(performance.now() - t0) });
      const comp = await this.compile([...flags, "main.y"], source, build ? ["out.wasm"] : []);
      if (comp.status !== 0) return done(false, comp.stdout + comp.stderr || "Compilation failed.");
      if (!build) return done(true, comp.stdout);
      const wasm = comp.files["out.wasm"];
      if (!wasm) return done(false, comp.stderr || "The compiler produced no module.");
      if (stage === "bytes") return done(true, hexDump(wasm));
      const run = await this.execute(wasm, (opts.args || "").trim().split(/\s+/).filter(Boolean));
      return done(run.ok, run.output);
    }
  };

  function hexDump(bytes, max = 65536) {
    const rows = [];
    for (let at = 0; at < bytes.length && at < max; at += 16) {
      const row = Array.from(bytes.subarray(at, at + 16));
      rows.push(at.toString(16).padStart(8, "0") + "  " +
        row.map((b) => b.toString(16).padStart(2, "0")).join(" ").padEnd(47) + "  " +
        row.map((b) => (b > 31 && b < 127 ? String.fromCharCode(b) : ".")).join(""));
    }
    if (bytes.length > max) rows.push(`… ${bytes.length - max} more bytes`);
    return rows.join("\n");
  }

  // ── App State & Targeted DOM Rendering (Zero Flash) ──────────────────────

  const State = {
    view: "book",
    chapterId: DATA.chapters[0]?.id || "",
    sandboxCode: DATA.examples[0]?.code || 'println("hello from Y");\n',
    sandboxOrig: DATA.examples[0]?.code || 'println("hello from Y");\n',
    sandboxExampleId: DATA.examples[0]?.id || ""
  };

  const $ = (id) => document.getElementById(id);

  function initTheme() {
    const saved = sessionStorage.getItem("y-book-theme");
    if (saved === "light") document.documentElement.classList.add("light");
    updateThemeBtn();
  }

  function updateThemeBtn() {
    const isLight = document.documentElement.classList.contains("light");
    $("theme-toggle").textContent = isLight ? "Dark" : "Light";
  }

  function renderSidebar() {
    const nav = $("sidebar-nav");
    const parts = new Map();
    for (const ch of DATA.chapters) {
      if (!parts.has(ch.part)) parts.set(ch.part, []);
      parts.get(ch.part).push(ch);
    }
    const frag = document.createDocumentFragment();
    for (const [partName, list] of parts.entries()) {
      const h = document.createElement("div");
      h.className = "nav-part";
      h.textContent = partName;
      frag.appendChild(h);
      for (const ch of list) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "nav-link";
        btn.dataset.chapterId = ch.id;
        btn.innerHTML = `<span class="nav-num">${escHtml(ch.num)}</span><span>${escHtml(ch.title)}</span>`;
        btn.addEventListener("click", () => {
          openChapter(ch.id);
          $("sidebar").classList.remove("open");
        });
        frag.appendChild(btn);
      }
    }
    nav.innerHTML = "";
    nav.appendChild(frag);
  }

  function updateActiveNav() {
    document.querySelectorAll(".nav-link").forEach((el) => {
      el.classList.toggle("active", el.dataset.chapterId === State.chapterId);
    });
  }

  function setView(viewName) {
    State.view = viewName;
    document.querySelectorAll(".top-tab").forEach((b) => {
      b.classList.toggle("active", b.dataset.view === viewName);
    });
    $("view-reader").hidden = !(viewName === "book" || viewName === "reference");
    $("view-sandbox").hidden = viewName !== "sandbox";
    $("view-examples").hidden = viewName !== "examples";

    const shell = $("shell");
    const tocCol = $("toc-col");
    const sidebar = $("sidebar");
    if (viewName === "sandbox" || viewName === "examples") {
      tocCol.hidden = true;
      sidebar.hidden = true;
      shell.className = "shell full-width";
    } else {
      tocCol.hidden = false;
      sidebar.hidden = false;
      shell.className = "shell";
    }
  }

  function enhanceRunnableBlocks(container) {
    container.querySelectorAll(".runnable-block").forEach((block) => {
      const exId = block.dataset.exampleId;
      const title = block.dataset.title || "Runnable example";
      const origCode = block.querySelector("code")?.textContent || "";

      const card = document.createElement("div");
      card.className = "runnable-card";
      card.innerHTML = `
        <div class="runnable-head">
          <span class="runnable-title">${escHtml(title)}</span>
          <div class="runnable-actions">
            <button type="button" class="primary-btn act-run">Run</button>
            <button type="button" class="ghost-btn act-reset">Reset</button>
            <button type="button" class="ghost-btn act-sandbox">Open in Sandbox</button>
          </div>
        </div>
        <div class="runnable-editor">
          <pre class="editor-hl" aria-hidden="true"><code class="lang-y"></code></pre>
          <textarea class="editor-input" spellcheck="false" autocomplete="off" autocorrect="off" autocapitalize="off" aria-label="${escHtml(title)}"></textarea>
        </div>
        <pre class="runnable-out" hidden></pre>
      `;

      const hl = card.querySelector(".editor-hl code");
      const ta = card.querySelector(".editor-input");
      const out = card.querySelector(".runnable-out");
      const runBtn = card.querySelector(".act-run");

      function syncCode(val) {
        ta.value = val;
        hl.innerHTML = highlightY(val + "\n");
        const lines = Math.max(3, val.split("\n").length);
        card.querySelector(".runnable-editor").style.height = (lines * 20.5 + 24) + "px";
      }
      syncCode(origCode);

      ta.addEventListener("input", () => syncCode(ta.value));
      ta.addEventListener("scroll", () => {
        card.querySelector(".editor-hl").scrollTop = ta.scrollTop;
        card.querySelector(".editor-hl").scrollLeft = ta.scrollLeft;
      });
      ta.addEventListener("keydown", (e) => {
        if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
          e.preventDefault();
          runBtn.click();
        }
      });

      card.querySelector(".act-reset").addEventListener("click", () => {
        syncCode(origCode);
        out.hidden = true;
      });

      card.querySelector(".act-sandbox").addEventListener("click", () => {
        loadIntoSandbox(ta.value, exId);
      });

      runBtn.addEventListener("click", async () => {
        runBtn.disabled = true;
        out.hidden = false;
        out.className = "runnable-out";
        out.textContent = "Compiling with ycc-web.js…";
        try {
          const res = await Engine.runCode(ta.value, { stage: "run", gc: "auto" });
          out.className = res.ok ? "runnable-out" : "runnable-out error";
          out.textContent = (res.output || (res.ok ? "(no output)" : "Error")) +
            `\n[done in ${res.ms}ms]`;
        } catch (err) {
          out.className = "runnable-out error";
          out.textContent = err.message;
        } finally {
          runBtn.disabled = false;
        }
      });

      block.replaceWith(card);
    });
  }

  function openChapter(id, pushHash = true) {
    const idx = DATA.chapters.findIndex((c) => c.id === id);
    if (idx < 0) return;
    const ch = DATA.chapters[idx];
    State.chapterId = ch.id;
    setView(ch.kind === "reference" ? "reference" : "book");
    updateActiveNav();

    $("doc-meta").textContent = `${ch.part} · ${ch.num}`;
    $("doc-title").textContent = ch.title;

    const body = $("doc-body");
    body.innerHTML = ch.html;
    enhanceRunnableBlocks(body);
    body.querySelectorAll("pre.static-code code").forEach(highlightCodeBlock);

    // Internal chapter links
    body.querySelectorAll("a[data-chapter]").forEach((a) => {
      a.addEventListener("click", (e) => {
        e.preventDefault();
        openChapter(a.dataset.chapter);
      });
    });

    // Right TOC
    const tocNav = $("toc-nav");
    tocNav.innerHTML = "";
    for (const h of ch.headings || []) {
      const a = document.createElement("a");
      a.className = `toc-link level-${h.level}`;
      a.href = `#${h.id}`;
      a.textContent = h.text;
      a.addEventListener("click", (e) => {
        e.preventDefault();
        const target = document.getElementById(h.id);
        if (target) target.scrollIntoView({ behavior: "smooth", block: "start" });
      });
      tocNav.appendChild(a);
    }

    // Pager
    const prev = DATA.chapters[idx - 1];
    const next = DATA.chapters[idx + 1];
    const prevBtn = $("prev-btn");
    const nextBtn = $("next-btn");
    if (prev) {
      prevBtn.textContent = `← ${prev.num} ${prev.title}`;
      prevBtn.onclick = () => openChapter(prev.id);
    } else {
      prevBtn.textContent = "";
      prevBtn.onclick = null;
    }
    if (next) {
      nextBtn.textContent = `${next.num} ${next.title} →`;
      nextBtn.onclick = () => openChapter(next.id);
    } else {
      nextBtn.textContent = "";
      nextBtn.onclick = null;
    }

    if (pushHash) {
      history.replaceState(null, "", `#chapter/${ch.id}`);
    }
    window.scrollTo({ top: 0 });
  }

  // ── Sandbox ──────────────────────────────────────────────────────────────

  function syncSandboxEditor(code) {
    State.sandboxCode = code;
    $("sandbox-editor").value = code;
    $("sandbox-hl").innerHTML = highlightY(code + "\n");
  }

  function loadIntoSandbox(code, exId = "") {
    State.sandboxOrig = code;
    State.sandboxExampleId = exId;
    if (exId && $("sandbox-preset").querySelector(`option[value="${exId}"]`)) {
      $("sandbox-preset").value = exId;
    }
    syncSandboxEditor(code);
    setView("sandbox");
    history.replaceState(null, "", "#sandbox");
  }

  async function runSandbox() {
    const btn = $("sandbox-run");
    const out = $("sandbox-output");
    const stage = $("opt-stage").value;
    const gc = $("opt-gc").value;
    const opt = $("opt-opt").checked ? "size" : "speed";
    const args = $("opt-args").value;

    $("sandbox-out-label").textContent = stage === "run" ? "Output" : `Inspect: ${stage}`;
    btn.disabled = true;
    out.textContent = "Compiling with ycc-web.js…";
    $("sandbox-timing").textContent = "";

    try {
      const res = await Engine.runCode($("sandbox-editor").value, { stage, gc, opt, args });
      $("sandbox-timing").textContent = `${res.ms}ms`;
      if (res.ok) {
        if (stage === "run") {
          out.textContent = res.output || "(program exited 0 with no output)";
        } else {
          out.innerHTML = highlightStage(res.output || "(empty stage output)", stage);
        }
      } else {
        out.textContent = res.output || "Compilation failed.";
      }
    } catch (err) {
      out.textContent = err.message;
    } finally {
      btn.disabled = false;
    }
  }

  function initSandbox() {
    const preset = $("sandbox-preset");
    preset.innerHTML = "";
    for (const ex of DATA.examples) {
      const opt = document.createElement("option");
      opt.value = ex.id;
      opt.textContent = `${ex.chapter} — ${ex.title}`;
      preset.appendChild(opt);
    }
    preset.addEventListener("change", () => {
      const ex = DATA.examples.find((e) => e.id === preset.value);
      if (ex) {
        State.sandboxOrig = ex.code;
        syncSandboxEditor(ex.code);
      }
    });

    const ed = $("sandbox-editor");
    const hlPre = ed.parentElement.querySelector(".editor-hl");
    ed.addEventListener("input", () => syncSandboxEditor(ed.value));
    ed.addEventListener("scroll", () => {
      hlPre.scrollTop = ed.scrollTop;
      hlPre.scrollLeft = ed.scrollLeft;
    });
    ed.addEventListener("keydown", (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
        e.preventDefault();
        runSandbox();
      }
    });

    $("sandbox-run").addEventListener("click", runSandbox);
    $("sandbox-reset").addEventListener("click", () => syncSandboxEditor(State.sandboxOrig));

    // Zero-space Options Popover
    const toggle = $("options-toggle");
    const pop = $("options-popover");
    toggle.addEventListener("click", (e) => {
      e.stopPropagation();
      const open = pop.hidden;
      pop.hidden = !open;
      toggle.setAttribute("aria-expanded", String(open));
    });
    document.addEventListener("click", (e) => {
      if (!pop.hidden && !pop.contains(e.target) && e.target !== toggle) {
        pop.hidden = true;
        toggle.setAttribute("aria-expanded", "false");
      }
    });
    $("opt-reload-engine").addEventListener("click", () => {
      pop.hidden = true;
      Engine.load(true).catch(() => {});
    });

    syncSandboxEditor(State.sandboxCode);
  }

  // ── Examples Directory ───────────────────────────────────────────────────

  function renderExamples(filter = "") {
    const grid = $("examples-grid");
    const q = filter.trim().toLowerCase();
    const list = DATA.examples.filter((ex) =>
      !q || ex.title.toLowerCase().includes(q) || ex.chapter.toLowerCase().includes(q) || ex.code.toLowerCase().includes(q)
    );
    grid.innerHTML = "";
    for (const ex of list) {
      const card = document.createElement("div");
      card.className = "ex-card";
      card.innerHTML = `
        <div class="ex-card-head">
          <span class="ex-card-title">${escHtml(ex.title)}</span>
          <span class="ex-card-chap">${escHtml(ex.chapter)}</span>
        </div>
        <pre><code class="lang-y">${highlightY(ex.code)}</code></pre>
        <div class="ex-card-foot">
          <button type="button" class="ghost-btn act-chap">Read chapter</button>
          <button type="button" class="primary-btn act-open">Open in Sandbox</button>
        </div>
      `;
      card.querySelector(".act-chap").addEventListener("click", () => openChapter(ex.chapter));
      card.querySelector(".act-open").addEventListener("click", () => loadIntoSandbox(ex.code, ex.id));
      grid.appendChild(card);
    }
  }

  // ── Search ───────────────────────────────────────────────────────────────

  function initSearch() {
    const input = $("search-input");
    const box = $("search-results");

    function runSearch() {
      const q = input.value.trim().toLowerCase();
      if (!q) { box.hidden = true; return; }
      const hits = [];
      for (const ch of DATA.chapters) {
        if (ch.title.toLowerCase().includes(q)) {
          hits.push({ title: ch.title, meta: `${ch.part} · ${ch.num}`, chapterId: ch.id });
        }
        for (const h of ch.headings || []) {
          if (h.text.toLowerCase().includes(q)) {
            hits.push({ title: h.text, meta: `${ch.num} ${ch.title}`, chapterId: ch.id, anchor: h.id });
          }
        }
      }
      box.innerHTML = "";
      if (hits.length === 0) {
        box.innerHTML = '<div class="search-item"><div class="search-item-meta">No matches</div></div>';
      } else {
        for (const hit of hits.slice(0, 12)) {
          const btn = document.createElement("button");
          btn.type = "button";
          btn.className = "search-item";
          btn.innerHTML = `<div class="search-item-title">${escHtml(hit.title)}</div><div class="search-item-meta">${escHtml(hit.meta)}</div>`;
          btn.addEventListener("click", () => {
            box.hidden = true;
            input.value = "";
            openChapter(hit.chapterId);
            if (hit.anchor) {
              setTimeout(() => document.getElementById(hit.anchor)?.scrollIntoView({ block: "start" }), 20);
            }
          });
          box.appendChild(btn);
        }
      }
      box.hidden = false;
    }

    input.addEventListener("input", runSearch);
    document.addEventListener("click", (e) => {
      if (!box.hidden && !box.contains(e.target) && e.target !== input) box.hidden = true;
    });
    document.addEventListener("keydown", (e) => {
      if (e.key === "/" && document.activeElement.tagName !== "INPUT" && document.activeElement.tagName !== "TEXTAREA") {
        e.preventDefault();
        input.focus();
      }
    });
  }

  // ── Bootstrap ────────────────────────────────────────────────────────────

  function init() {
    initTheme();
    $("version-badge").textContent = "v" + (DATA.version || "0.1");
    renderSidebar();
    initSandbox();
    renderExamples();
    initSearch();

    $("theme-toggle").addEventListener("click", () => {
      const isLight = document.documentElement.classList.toggle("light");
      sessionStorage.setItem("y-book-theme", isLight ? "light" : "dark");
      updateThemeBtn();
    });

    $("menu-toggle").addEventListener("click", () => {
      $("sidebar").classList.toggle("open");
    });

    $("brand-link").addEventListener("click", (e) => {
      e.preventDefault();
      if (DATA.chapters[0]) openChapter(DATA.chapters[0].id);
    });

    document.querySelectorAll(".top-tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        const v = btn.dataset.view;
        if (v === "book") {
          const cur = DATA.chapters.find((c) => c.id === State.chapterId && c.kind === "handbook");
          openChapter(cur ? cur.id : (DATA.chapters.find((c) => c.kind === "handbook")?.id || DATA.chapters[0]?.id));
        } else if (v === "reference") {
          const cur = DATA.chapters.find((c) => c.id === State.chapterId && c.kind === "reference");
          openChapter(cur ? cur.id : (DATA.chapters.find((c) => c.kind === "reference")?.id || DATA.chapters[0]?.id));
        } else if (v === "sandbox") {
          setView("sandbox");
          history.replaceState(null, "", "#sandbox");
        } else if (v === "examples") {
          setView("examples");
          history.replaceState(null, "", "#examples");
        }
      });
    });

    $("examples-filter-input").addEventListener("input", (e) => renderExamples(e.target.value));

    // Initial route from hash
    const hash = location.hash || "";
    if (hash === "#sandbox") {
      setView("sandbox");
    } else if (hash === "#examples") {
      setView("examples");
    } else if (hash.startsWith("#chapter/")) {
      const cid = hash.slice("#chapter/".length);
      if (DATA.chapters.some((c) => c.id === cid)) openChapter(cid, false);
      else if (DATA.chapters[0]) openChapter(DATA.chapters[0].id, false);
    } else if (DATA.chapters[0]) {
      openChapter(DATA.chapters[0].id, false);
    }
  }

  document.addEventListener("DOMContentLoaded", init);
})();
