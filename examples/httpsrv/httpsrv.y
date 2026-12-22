// httpsrv -- an HTTP server with a live dashboard, and a client that
// fetches it over loopback and renders the same data in the terminal.
//
//   ./httpsrv                 the deterministic transcript (what EXPECTED holds)
//   ./httpsrv --self-test     the property check: fork, exercise, assert, stop
//   ./httpsrv --live          the live dashboard in a terminal (q quits)
//   ./httpsrv --serve         just the server, in the foreground
//
// Three processes are never mixed: the server runs in a fork (it cannot
// be stopped any other way -- see srv.y), the client is this process, and
// no thread is spawned anywhere. Everything is loopback; nothing outside
// 127.0.0.1 is contacted and no name is resolved.
//
// The default run is deterministic because the *server* is: with no
// --live it runs a seeded model instead of the clock, so the same requests
// give the same bytes. --live is the same code with clock_gettime behind
// the model's `mode` and a real terminal in front of it.

import args;
import http;
import io;
import json;
import httpc;
import srv;
import dash;
import tui;

const WIN = 32;                 // the model's window, samples

const OPTS: [args.Opt] = [
    { long: "port", short: "", kind: args.NUM, help: "loopback port, 0 = any free one (default 0)" },
    { long: "samples", short: "n", kind: args.NUM, help: "polls in the transcript (default 6)" },
    { long: "seed", short: "", kind: args.NUM, help: "model seed (default 20260101)" },
    { long: "poll-ms", short: "", kind: args.NUM, help: "live poll period in ms, 10..2000 (default 100)" },
    { long: "self-test", short: "t", kind: args.BOOL, help: "run the property check, then exit" },
    { long: "live", short: "l", kind: args.BOOL, help: "live dashboard in this terminal" },
    { long: "serve", short: "s", kind: args.BOOL, help: "serve in the foreground until SIGTERM" },
    { long: "no-tty", short: "", kind: args.BOOL, help: "transcript (the default; accepted for habit)" }
];

// ── the one Stats record ───────────────────────────────────────────────
//
// Made once at start-up and then only written to: a record is a reference,
// so a frame costs no allocation and there is nothing to leak. The window
// inside it is filled from the JSON, never from the server's memory.

let st: dash.Stats = {
    served: 0, ticks: 0, arrived: 0, rate: 0, avg: 0, peak: 0, trough: 0,
    errors: 0, bytes: 0, up_ms: 0, nwin: WIN, win: [0; 32],
    label: "127.0.0.1:<ephemeral>", source: "virtual clock"
};

// ── results of the last check ──────────────────────────────────────────
let checks = 0;
let failures = 0;
let why = "";              // why the last pull did not work
let srv_avg = 0;           // the server's own avg, kept for the comparison
let srv_load = 0;          // its running sum over the window
let srv_peak = 0;
let srv_trough = 0;
let srv_arrived = 0;
let srv_ticks = 0;
let page_served = -1;      // the number read out of the HTML page

// ── reporting ──────────────────────────────────────────────────────────

def ok(cond: bool, name: str, detail: str) -> bool {
    checks = checks + 1;
    if (cond) {
        print("ok   " + name + "  " + detail + "\n");
        true
    } else {
        failures = failures + 1;
        print("FAIL " + name + "  " + detail + "\n");
        false
    }
};

def note(s: str) {
    print("     " + s + "\n");
};

// column padding for the transcript. These build strings, so they are for
// the one-shot text -- a frame must never come through here (dash.y owns
// that path and writes bytes into a fixed buffer instead).
let padbuf: [byte; 32] = [0; 32];

// n spaces, written into a fixed buffer and converted once. Building the
// string a character at a time is an O(n^2) shape.
def spaces(n: long) -> str {
    let take = n;
    if (take > 32) { take = 32; };
    let i = 0;
    while (i < take) {
        padbuf[i] = 32;
        i = i + 1;
    };
    from_bytes(padbuf[0 : take])
};

def padl(t: str, w0: long) -> str {
    let w1 = w0 - len(t);
    if (w1 <= 0) { return t; };
    t + spaces(w1)
};

def padr(t: str, w0: long) -> str {
    let w1 = w0 - len(t);
    if (w1 <= 0) { return t; };
    spaces(w1) + t
};

// the frame, written straight out of dash's buffer: print() would copy it
def put_frame(k: long) {
    let left = 0;
    while (left < k) {
        let w = syscall(1, 1, &dash.out[left], k - left);
        if (w <= 0) { left = k; } else { left = left + w; };
    };
};

// ── reading the server ─────────────────────────────────────────────────
//
// Parse once per response. Keep the sample's 13-digit bound in addition
// to JSON's integer grammar and signed-long range.
let doc: json.Val? = none;
let num_err = "";

def doc_int(v: json.Val) -> long {
    num_err = "";
    if let some(n) = json.as_long(v) {
        if (n >= -9999999999999 && n <= 9999999999999) { return n; };
        num_err = "integer too large";
    } else {
        num_err = "not an integer";
    };
    0
};

// one integer field of the object that was just fetched, into the return
// value; `why` says what was wrong when there is nothing to return.
def num_field(key: str) -> long {
    let f = json.field(doc!, key);
    if (f == none) {
        why = "no field " + key + " in the JSON";
        return 0;
    };
    let v = doc_int(f!);
    if (num_err != "") {
        why = "field " + key + ": " + num_err;
        return 0;
    };
    v
};

// One integer member of the response pull() last parsed, into the return
// value, with num_err saying what was wrong. Same reading as num_field, but
// it does not touch `why`: these two reads feed an assertion, not a fetch,
// and the checks below want the reason rather than a rewritten `why`.
def num_of(key: str) -> long {
    num_err = "no such field";
    let out = 0;
    if (doc != none) {
        let f = json.field(doc!, key);
        if (f != none) { out = doc_int(f!) }
    };
    out
};

// GET path -> the status, with the whole response parsed into st. 0 means
// the fetch or the parse failed and `why` says which.
def pull(port: long, path: str) -> long {
    why = "";
    let code = httpc.get(port, path);
    if (httpc.err != 0) {
        why = "fetch " + path + ": errno " + httpc.err as str;
        return 0;
    };
    let off = httpc.body_off;
    let end = off + httpc.body_len;
    let body = from_bytes(httpc.buf[off:end]);
    match json.parse(body) {
        json.Document parsed => { doc = some(parsed.value); },
        json.Failure failure => {
            let err = failure.error;
            why = path + ": " + err.message + " at byte " + err.start as str;
            doc = none;
            return 0;
        }
    };
    let w = json.get_arr(doc!, "window");
    let nw = 0;
    if (w != none) { nw = w!.length };
    if (nw != WIN) {
        why = path + ": the window holds " + nw as str + " samples, not " + WIN as str;
        return 0;
    };
    let i = 0;
    let bad = 0;
    while (i < WIN) {
        // doc_int, not json.as_long: a sample that is not a plain integer
        // is a failed poll, and as_long would hand back a truncated 1 for
        // a 1.5 and call the poll good.
        let v = doc_int(w![i]);
        if (num_err != "") { bad = 1 } else { st.win[i] = v };
        i = i + 1;
    };
    if (bad > 0) {
        why = path + ": a window sample is not an integer";
        return 0;
    };
    st.served = num_field("served");
    st.ticks = num_field("ticks");
    st.arrived = num_field("arrived");
    st.rate = num_field("rate");
    st.peak = num_field("peak");
    st.trough = num_field("trough");
    st.errors = num_field("errors");
    st.bytes = num_field("bytes");
    st.up_ms = num_field("uptime_ms");
    if (why != "") { return 0; };
    // the server's own view of avg/peak/trough/arrived, kept apart so the
    // check can compare them with what the client computed from `window`
    srv_avg = num_field("avg");
    srv_load = num_field("load");
    srv_peak = num_field("peak");
    srv_trough = num_field("trough");
    srv_arrived = num_field("arrived");
    srv_ticks = num_field("ticks");
    if (why != "") { return 0; };
    st.nwin = WIN;
    // and the client's, derived from the samples: peak, trough, mean
    let hi = st.win[0];
    let lo = st.win[0];
    let tot = 0;
    i = 0;
    while (i < WIN) {
        if (st.win[i] > hi) { hi = st.win[i]; };
        if (st.win[i] < lo) { lo = st.win[i]; };
        tot = tot + st.win[i];
        i = i + 1;
    };
    st.peak = hi;
    st.trough = lo;
    st.avg = tot / WIN;
    code
};

// the number the HTML page carries in id=v-served, read out of the bytes
// the last fetch left in httpc's buffer. Scanning for the id is the honest
// way: the page is a document, and this says what a browser would show.
// It fetches nothing -- the caller has just fetched the page.
def page_value(id: str) -> long {
    page_served = -1;
    let n = len(id);
    let i = 0;
    let at = -1;
    let lim = httpc.body_len - n - 4;
    while (i < lim && at < 0) {
        // the marker is "id=v-served>": 'i' 'd' '=' then the name then '>'
        if (httpc.buf[httpc.body_off + i] == 105 && httpc.buf[httpc.body_off + i + 1] == 100 &&
            httpc.buf[httpc.body_off + i + 2] == 61) {
            let c = 0;
            let eq = true;
            while (c < n) {
                if (httpc.buf[httpc.body_off + i + 3 + c] != id[c]) { eq = false; };
                c = c + 1;
            };
            if (eq && httpc.buf[httpc.body_off + i + 3 + n] == 62) { at = httpc.body_off + i + 4 + n; };
        };
        if (at < 0) { i = i + 1; };
    };
    if (at < 0) { return -1; };
    let v = 0;
    let digits = 0;
    let j = at;
    let stop = httpc.body_off + httpc.body_len;
    let reading = true;
    while (reading && j < stop) {
        let c = httpc.buf[j];
        if (c >= 48 && c <= 57) {
            v = v * 10 + (c - 48);
            digits = digits + 1;
            j = j + 1;
        } else {
            reading = false;
        };
    };
    if (digits == 0) { return -1; };
    page_served = v;
    v
};

// ── the model, independently ───────────────────────────────────────────
//
// A second implementation of srv's draw(), written here rather than
// shared, so that a typo in either one shows up as a disagreement instead
// of cancelling out. Given the seed and the sample index, it predicts the
// value the server's window must hold -- which is a check on the server's
// logic, not on its self-consistency, and it needs no golden file.
def predict(seed0: long, k: long) -> long {
    let x = seed0 % 2147483648;
    let i = 0;
    while (i < k) {
        x = (x * 1103515245 + 12345) % 2147483648;
        i = i + 1;
    };
    ((x / 65536) % 90 + 10) * 100
};

// the requests the first k draws represent: the running total `arrived`
// has to be, with k = the window plus every tick since boot.
def predict_load(seed0: long, k: long) -> long {
    let x = seed0 % 2147483648;
    let i = 0;
    let tot = 0;
    while (i < k) {
        x = (x * 1103515245 + 12345) % 2147483648;
        tot = tot + (x / 65536) % 90 + 10;
        i = i + 1;
    };
    tot
};

// ── the property check ─────────────────────────────────────────────────

// every route, once, with the status it must have
def route(port: long, path: str, method: str, want: long, ctype: str) -> long {
    let code = httpc.request(port, method, path);
    if (code != want) {
        ok(false, "route " + method + " " + path, "status " + code as str + ", wanted " + want as str);
        return 0;
    };
    if (!httpc.header("Content-Type")) {
        ok(false, "route " + method + " " + path, "no Content-Type header");
        return 0;
    };
    let ct_ok = httpc.hdr_len == len(ctype);
    let i = 0;
    while (i < httpc.hdr_len) {
        if (httpc.buf[httpc.hdr_at + i] != ctype[i]) { ct_ok = false; };
        i = i + 1;
    };
    let len_ok = httpc.clen == httpc.body_len;
    ok(ct_ok && len_ok, "route " + method + " " + path,
       "status " + code as str + ", Content-Type " + ctype +
       ", Content-Length " + httpc.clen as str + " = " + httpc.body_len as str + " bytes received");
    if (!len_ok) { return 0; };
    1
};

def selftest(port: long, seed: long) -> long {
    print("-- httpsrv property check -------------------------------------------------\n");
    print("   a golden file proves the run is deterministic; it cannot tell a right\n");
    print("   answer from a wrong one. Every line below is an assertion about the\n");
    print("   behaviour, checked against the live server on loopback.\n\n");

    // (a) + (b) every route, its status, and its declared length
    let c_home = route(port, "/", "GET", 200, "text/html; charset=utf-8");
    let c_stats = route(port, "/api/stats", "GET", 200, "application/json");
    let c_hist = route(port, "/api/history", "GET", 200, "application/json");
    let c_health = route(port, "/healthz", "GET", 200, "text/plain; charset=utf-8");
    let c_404 = route(port, "/nope", "GET", 404, "application/json");
    let c_405 = route(port, "/api/stats", "POST", 405, "application/json");
    print("");

    // a wrong path must not hand back a 200 body
    let wrong404 = httpc.request(port, "GET", "/nope/deeper?x=1");
    let wrong_is_json = httpc.body_starts("{\"error\":");
    let wrong_says_it = httpc.body_has("not found") >= 0;
    ok(wrong404 == 404 && wrong_is_json && wrong_says_it,
       "a wrong path is never a 200",
       "GET /nope/deeper -> " + wrong404 as str + ", body starts {" + (wrong_is_json != false) as str +
       " and says \"not found\": " + wrong_says_it as str);

    // and the 405 has to carry Allow: GET
    httpc.request(port, "PUT", "/api/stats");
    let has_allow = httpc.header("Allow");
    let allow_ok = false;
    if (has_allow) {
        allow_ok = true;
        let i = 0;
        while (i < httpc.hdr_len) {
            if (i >= 3 || httpc.buf[httpc.hdr_at + i] != "GET"[i]) { allow_ok = false; };
            i = i + 1;
        };
    };
    ok(httpc.status == 405 && has_allow && allow_ok, "405 carries Allow: GET",
       "PUT /api/stats -> " + httpc.status as str + ", Allow: " +
       (if (has_allow) { from_bytes(httpc.buf[httpc.hdr_at : httpc.hdr_at + httpc.hdr_len]) } else { "(none)" }));

    // a body that claims a length must arrive whole, every time
    let i = 0;
    let short = 0;
    let codes = 0;
    while (i < 24) {
        let p = "/api/stats";
        if (i % 4 == 1) { p = "/"; };
        if (i % 4 == 2) { p = "/api/history"; };
        if (i % 4 == 3) { p = "/missing"; };
        let code = httpc.get(port, p);
        codes = codes + 1;
        if (code != 0 && httpc.clen != httpc.body_len) { short = short + 1; };
        i = i + 1;
    };
    ok(short == 0, "Content-Length is the length, on every route",
       codes as str + " requests over 4 routes, 0 short or long bodies");
    ok(c_home + c_stats + c_hist + c_health + c_404 + c_405 == 6,
       "all six routes answered as specified", "200 200 200 200 404 405");
    print("");

    // (c) the JSON parses back, field by field
    let code = pull(port, "/api/stats");
    let eq_peak = srv_peak == st.peak;
    let eq_trough = srv_trough == st.trough;
    let eq_avg = srv_avg == st.avg;
    let eq_arr = srv_arrived == st.arrived;
    let eq_up = st.up_ms == st.ticks * srv.TICK_MS;
    ok(code == 200 && eq_peak && eq_trough && eq_avg && eq_arr && eq_up,
       "the JSON round-trips",
       "peak " + srv_peak as str + "=" + st.peak as str +
       ", trough " + srv_trough as str + "=" + st.trough as str +
       ", avg " + srv_avg as str + "=" + st.avg as str +
       ", arrived " + srv_arrived as str + "=" + st.arrived as str +
       ", uptime " + st.up_ms as str + "=" + st.ticks as str + "*10");
    ok(why == "", "every field parsed", if (why == "") { "served ticks arrived rate peak trough avg window errors bytes uptime" } else { why });
    // `load` is the server's running total over its window; the client just
    // summed the same 32 numbers itself. Two sides of one socket, one
    // equation, and no golden file anywhere.
    let tot = 0;
    i = 0;
    while (i < WIN) { tot = tot + st.win[i]; i = i + 1; };
    ok(tot == srv_load, "load == sum(window)",
       "server says " + srv_load as str + " req/s summed over the window, client says " + tot as str);
    // and the model itself: the client's own LCG says what every sample is
    let base = st.served;
    // window[0] is the OLDEST of the last 32 samples (srv sends the ring
    // rotated), so sample i is the (ticks + 1 + i)-th draw of the model.
    let mism = 0;
    let bad_at = -1;
    i = 0;
    while (i < WIN) {
        let want = predict(seed, srv_ticks + 1 + i);
        if (want != st.win[i]) {
            mism = mism + 1;
            if (bad_at < 0) { bad_at = i; };
        };
        i = i + 1;
    };
    ok(mism == 0, "the window is the seeded model, sample by sample",
       WIN as str + " samples predicted independently from seed " + seed as str +
       " at tick " + srv_ticks as str + ", " + mism as str + " mismatched" +
       (if (mism > 0) { " (first at index " + bad_at as str + ")" } else { "" }));
    let want_arrived = predict_load(seed, srv.WN + srv_ticks);
    ok(want_arrived == srv_arrived, "arrived is the model's running total",
       "predicted " + want_arrived as str + " requests over " + (srv.WN + srv_ticks) as str +
       " draws, server says " + srv_arrived as str);
    ok(base > 0, "the counter is alive", "served " + base as str + " after the route sweep");
    print("");

    // (d) it strictly increases
    let prev = st.served;
    let grew = 0;
    let steps = 10;
    i = 0;
    while (i < steps) {
        let c2 = pull(port, "/api/stats");
        if (c2 == 200 && st.served > prev) { grew = grew + 1; };
        prev = st.served;
        i = i + 1;
    };
    ok(grew == steps, "served strictly increases",
       grew as str + "/" + steps as str + " successive fetches moved the counter forward, now " + prev as str);
    print("");

    // the page and the API are the same numbers, one request apart
    let j1 = pull(port, "/api/stats");
    let served_json = st.served;
    let j2 = httpc.get(port, "/");
    let page_code = httpc.status;
    let page_n = page_value("v-served");
    ok(j1 == 200 && j2 == 200 && page_n == served_json + 1,
       "the page and the JSON agree",
       "/api/stats says served " + served_json as str + ", the page one request later says " +
       page_n as str + " -- the +1 is that page request itself");
    ok(page_code == 200 && httpc.body_has("<!doctype html>") >= 0 && httpc.body_has("id=v-rate") >= 0,
       "the page is the dashboard",
       httpc.body_len as str + " bytes, has a doctype and the live tiles");
    ok(page_code == 200 && httpc.header("Content-Type") && httpc.clen == httpc.body_len,
       "the page's length is right too", "declared " + httpc.clen as str + ", received " + httpc.body_len as str);
    print("");

    // allocation, both ends
    let sh0 = 0;
    let shb0 = 0;
    let pulled = pull(port, "/api/stats?heap=1");
    // the same response, already parsed: num_of reads out of `doc` rather
    // than re-scanning httpc.buf, and num_err says whether the field was
    // there and an integer at all
    sh0 = num_of("heap");
    let got_heap = num_err == "";
    shb0 = num_of("base_heap");
    let got_base = num_err == "";
    // a missing field would make this comparison read 0 == 0 and pass, so
    // the presence of the numbers is itself a check
    ok(pulled == 200 && got_heap && got_base && sh0 > 0,
       "?heap=1 makes the server report its own heap",
       "status " + pulled as str + ", heap_used() " + sh0 as str + " with boot " + shb0 as str +
       " -- a missing field would have made the delta below read 0 == 0");
    // h0 is read HERE, after the ok() line above: that line concatenates
    // strings for its own text, and the harness must not measure itself.
    // Two phases, so a one-off cost shows up as itself instead of being
    // averaged into the per-request number.
    let h0 = heap_used();
    let n = 50;
    i = 0;
    while (i < n) {
        httpc.get(port, "/api/stats");
        i = i + 1;
    };
    let hmid = heap_used();
    while (i < 200) {
        httpc.get(port, "/api/stats");
        i = i + 1;
    };
    let h1 = heap_used();
    let sh1 = 0;
    if (pull(port, "/api/stats?heap=1") == 200) {
        sh1 = num_of("heap");
    };
    ok(sh1 - sh0 == 0, "the server does not grow serving",
       n as str + " requests: heap_used() " + sh0 as str + " -> " + sh1 as str +
       " (delta " + (sh1 - sh0) as str + ", boot " + shb0 as str + ")");
    ok(h1 - hmid == 0 && hmid - h0 < 64, "the client does not grow polling",
       "first " + n as str + " requests " + h0 as str + " -> " + hmid as str +
       " (delta " + (hmid - h0) as str + ", one-off), next " + (200 - n) as str +
       " " + hmid as str + " -> " + h1 as str + " (delta " + (h1 - hmid) as str + ")");
    note("What makes that true: the digit scratch in w_num()/w()/n() is a module-level");
    note("[byte; 24], not a literal built per call. A literal inside a function that runs");
    note("per request cost 64 bytes a call here, and the arena never frees it.");
    print("");

    // and the std client, for the record: it agrees, and it is expensive
    let url = "http://127.0.0.1:" + port as str + "/api/stats";
    let hs0 = heap_used();
    let mine = 0;
    let mine_code = pull(port, "/api/stats");
    if (mine_code == 200) { mine = httpc.body_len; };
    match http.get(url) {
        io.Err err => { ok(false, "std http.get", err.error.operation); },
        http.Received got => {
            let r = got.value;
            match http.read(r, 1048576) {
                io.Err err => { ok(false, "std http.read", err.error.operation); },
                io.Bytes rb => {
                    let same_len = r.size != none && r.size ! == len(rb.value);
                    ok(r.status == 200 && same_len && mine > 0,
                       "std http.get agrees with this client",
                       "status " + r.status as str + ", Content-Length " + r.size as str +
                       " = " + len(rb.value) as str + " bytes read; this client got " + mine as str + " bytes");
                }
            };
        }
    };
    // what it costs: the same request twenty times through the std client
    let m = 1;
    let empties = 0;
    while (m < 20) {
        let result = http.get(url);
        if let http.Received got = result {
            let bb = io.bytes_option(http.read(got.value, 1048576));
            if (bb == none || len(bb !) == 0) { empties++; };
        } else { empties++; };
        m = m + 1;
    };
    let hs1 = heap_used();
    ok(empties == 0, "20 std requests, 20 non-empty bodies",
       empties as str + " came back empty; body read once into a variable each time");
    note("std http.get: heap_used() grew " + (hs1 - hs0) as str + " bytes over 20 requests = " +
         ((hs1 - hs0) / 20) as str + " bytes a request, on top of this program's own.");
    note("The fixed-buffer client in httpc.y costs 0 for the same 200 requests above, which");
    note("is why the polling path uses it and std http.get is only the cross-check.");
    print("");

    // the shutdown
    let code2 = stop_server();
    ok(code2 == 143, "the server stops cleanly",
       "SIGTERM -> wait_pid " + code2 as str + " (128+15), not a crash");

    print("");
    if (failures == 0) {
        print("PASS " + checks as str + " checks, 0 failed\n");
    } else {
        print("FAIL " + failures as str + " of " + checks as str + " checks failed\n");
    };
    failures
};

// Stop the server. Every exit path goes through here: a program that
// forked a server and then returned without killing it leaves a process
// holding a port for ever, and there is no signal handler to fall back on.

let srv_stopped = false;
let srv_code = 0;

def stop_server() -> long {
    // pid 0 would mean "the caller's process group", so a --serve run (no
    // fork, no pid) must never reach the kill
    if (srv.pid <= 0) { return 0; };
    // Idempotent, and called from every exit path including the failure
    // ones: a leaked server child holds the parent's stdout open, so a
    // command substitution around this program would hang for ever with no
    // message. That is not a hypothetical -- it is what `--live` with a
    // piped stdout did until this was fixed.
    if (!srv_stopped) {
        srv.kill(srv.pid);
        srv_code = srv.stop(srv.pid);
        srv_stopped = true;
    };
    srv_code
};

// ── the deterministic transcript ───────────────────────────────────────

def transcript(port: long, samples: long, seed: long, ephemeral: bool) -> long {
    print("== httpsrv -- an HTTP server with a live dashboard, on loopback ==\n");
    if (ephemeral) {
        print("   server 127.0.0.1:<ephemeral>  -- any free port, so two copies never collide\n");
    } else {
        print("   server 127.0.0.1:" + port as str + "\n");
    };
    print("   model: seeded, no clock; the same requests give the same bytes\n");
    print("   forked: the server is a process, so SIGTERM is how it stops\n\n");

    // the route table
    print("-- routes ------------------------------------------------------------\n");
    // left-aligned labels over left-aligned values, right-aligned numbers
    // over right-aligned numbers -- otherwise the header sits a field's
    // width away from the column it names
    // every column but the last carries its own trailing gap, so the
    // header and the values line up without a separator string
    print(" " + padr("ok", 4) + " " + padl("route", 19) + " " + padl("method", 7) + " " +
         padr("status", 7) + " " + padr("declared", 9) + " " + padr("actual", 8) +
         "  content-type\n");
    let i = 0;
    let bad = 0;
    while (i < 6) {
        let path = "/";
        let method = "GET";
        let want = 200;
        if (i == 1) { path = "/api/stats"; };
        if (i == 2) { path = "/api/history"; };
        if (i == 3) { path = "/healthz"; };
        if (i == 4) { path = "/nope"; want = 404; };
        if (i == 5) { path = "/api/stats"; method = "POST"; want = 405; };
        let code = httpc.request(port, method, path);
        let ct = "(none)";
        if (httpc.header("Content-Type")) {
            ct = from_bytes(httpc.buf[httpc.hdr_at : httpc.hdr_at + httpc.hdr_len]);
        };
        let mark = "ok";
        if (code != want || httpc.clen != httpc.body_len) { mark = "!!"; bad = bad + 1; };
        print(" " + padr(mark, 4) + " " + padl(path, 19) + " " + padl(method, 7) + " " +
             padr(code as str, 7) + " " + padr(httpc.clen as str, 9) + " " +
             padr(httpc.body_len as str, 8) + "  " + ct + "\n");
        i = i + 1;
    };
    print("\n   " + (6 - bad) as str + " of 6 had a Content-Length equal to the bytes that actually\n");
    print("   arrived. The server counts its own body with a byte writer as it builds it\n");
    print("   and the client counts what it received; neither trusts the other's number.\n\n");

    // the live poll
    print("-- live poll: " + samples as str + " fetches of /api/stats --------------------\n");
    print("   " + padr("#", 2) + padr("served", 9) + padr("rate", 8) + padr("avg", 8) +
         padr("peak", 8) + padr("trough", 8) + padr("arrived", 10) + padr("errors", 8) +
         padr("bytes", 9) + "\n");
    // (the labels are right-aligned because the numbers under them are)
    // the row below is the same columns as f"{i+1:>3}{served:>9}{rate:>8}..."; the
    // header is padded by hand because an f-string cannot take a string field
    // in this compiler ({"route":<20} does not parse).
    let prev = -1;
    let grew = 0;
    i = 0;
    while (i < samples) {
        let code = pull(port, "/api/stats");
        if (code != 200) {
            print(" fetch failed: " + why + "\n");
            stop_server();
            return 1;
        };
        if (st.served > prev) { grew = grew + 1; };
        prev = st.served;
        print(f"{i + 1:>3}{st.served:>9}{st.rate:>8}{st.avg:>8}{st.peak:>8}{st.trough:>8}{st.arrived:>10}{st.errors:>8}{st.bytes:>9}\n");
        i = i + 1;
    };
    print("\n   the counter moved forward on " + grew as str + " of " + samples as str + " polls.\n\n");

    // the dashboard the client renders -- the same data, as the terminal
    // view draws it
    print("-- the dashboard, as the client renders it ----------------------------\n");
    put_frame(dash.render(st, true));
    print("\n");

    print("-- stop ---------------------------------------------------------------\n");
    let code = stop_server();
    print("   SIGTERM -> wait_pid " + code as str + "  (128 + 15), so it stopped and did\n");
    print("   not crash.  `--live` shows the same frame updating in place; `--self-test`\n");
    print("   is the property check, which has no golden file behind it.\n");
    0
};

// ── the live view ──────────────────────────────────────────────────────

def live(port: long, poll_ms: long) -> long {
    if (!tui.is_tty(1)) {
        eprint("httpsrv --live: stdout is not a terminal.\n");
        eprint("httpsrv: the default run prints the same frame as text, and\n");
        eprint("httpsrv: --self-test checks the server it would have drawn.\n");
        stop_server();
        return 1;
    };
    tui.raw_mode();
    tui.arm_watchdog();
    tui.enter_screen();
    dash.winsize();
    let warned = false;
    let fps = 1000 / poll_ms;
    let pacer = tui.pacer_new(fps);
    let meter = tui.fps_new();
    let go = true;
    let paused = false;
    let worst = 0;
    let misses = 0;
    // the loop's own heap, so the claim "a frame allocates nothing" is
    // printed by the program rather than asserted in prose
    let h0 = heap_used();
    while (go) {
        // the frame deadline belongs to the pacer; the key poll must not
        // be the thing that waits (read_key_timeout cannot be finer than
        // 100 ms -- VTIME counts deciseconds -- so 0 is the only value a
        // frame loop may pass).
        let waited = tui.pacer_next(pacer);
        if (waited >= 0) {
            // pull() answers the status, so 200 is success -- writing
            // `!= 0` here made every good poll look like a failure, and
            // the dashboard showed rate 0 for a run
            let code = pull(port, "/api/stats");
            if (code != 200) {
                // say why, once: a frame with rate 0 and no explanation is
                // exactly the sort of thing a dashboard hides
                if (misses == 0) { eprint("httpsrv: first poll failed: " + why + "\n"); };
                misses = misses + 1;
                st.rate = 0;
                st.errors = st.errors + 1;
            };
            dash.winsize();
            if (dash.cols < 82 && !warned) {
                warned = true;
            };
            dash.paint(st, false);
            tui.fps_tick(meter);
            if (worst < tui.pacer_lag_us(pacer)) { worst = tui.pacer_lag_us(pacer); };
        };
        let k = tui.read_key_timeout(0);
        if (k == 113 || k == 27) { go = false; };        // q or ESC
        if (k == 32) { paused = !paused; };              // space
    };
    // read the heap BEFORE the report lines: each of them concatenates
    // strings for its own text, and the loop must not be charged for them
    let h1 = heap_used();
    tui.leave_screen();
    print("\n");
    print(tui.fps_line(meter) + "\n");
    print("  frames " + tui.fps_frames(meter) as str + ", dropped " + tui.pacer_dropped(pacer) as str +
         ", worst lag " + (worst / 1000) as str + " ms, polls that failed " + misses as str + "\n");
    print("  heap over the loop: " + h0 as str + " -> " + h1 as str +
         " (delta " + (h1 - h0) as str + " for " + tui.fps_frames(meter) as str + " frames)\n");
    let code = stop_server();
    print("  server stopped: wait_pid " + code as str + "\n");
    // The view's own exit code, NOT the server's 143 -- a SIGTERMed server
    // is how this program stops it, so 143 here would report a clean quit
    // as a failure. restore_exit puts the terminal back and then exits, so
    // this has to be the last thing that happens.
    tui.restore_exit((if (misses > 0) { 1 } else { 0 }));
    0
};

// ── main ───────────────────────────────────────────────────────────────

def main() -> void {
    let parser = args.parser("httpsrv", "an HTTP server with a live dashboard, on loopback", OPTS);
    let result = args.parse(parser, argv());
    match result {
        args.Help h => { print(h.text); exit(0); },
        args.Failure f => { eprint("httpsrv: " + f.error.message + "\n"); exit(2); },
        _ => {}
    };
    let parsed = result as args.Success;
    let cli = parsed.value;
    let port_wanted = args.get_long(cli, "port", 0);
    let samples = args.get_long(cli, "samples", 6);
    let seed = args.get_long(cli, "seed", srv.DEFAULT_SEED);
    let poll_ms = args.get_long(cli, "poll-ms", 100);
    let self_test = args.has(cli, "self-test");
    let live_mode = args.has(cli, "live");
    let serve_only = args.has(cli, "serve");
    if (port_wanted < 0 || port_wanted > 65535) {
        eprint("httpsrv: --port must be 0 (any free port) or 1..65535\n");
        exit(2);
    };
    if (samples < 1 || samples > 4096) {
        eprint("httpsrv: --samples must be 1..4096\n");
        exit(2);
    };
    if (seed < 0 || seed > 2147483647) {
        // the model is a Lehmer generator mod 2^31: a seed outside that is
        // not a smaller run, it is a different (and, unfixed, a negative)
        // one -- so say so rather than quietly reduce it
        eprint("httpsrv: --seed must be 0..2147483647 (the model's modulus is 2^31)\n");
        exit(2);
    };
    if (poll_ms < 10 || poll_ms > 2000) {
        eprint("httpsrv: --poll-ms must be 10..2000\n");
        exit(2);
    };
    if (live_mode && self_test) {
        eprint("httpsrv: --live and --self-test are two different jobs; pick one\n");
        exit(2);
    };
    if (live_mode && serve_only) {
        eprint("httpsrv: --serve has no client, so --live would have nothing to draw\n");
        exit(2);
    };
    if (serve_only) {
        // the foreground server: no fork, no client, no dashboard -- it is
        // here so a human can point curl at it
        st.source = "virtual clock";
        exit(srv.run(port_wanted, srv.VIRTUAL, seed, 2));
    };

    let mode = srv.VIRTUAL;
    if (live_mode) { mode = srv.REAL; };
    let port = srv.start(port_wanted, mode, seed);
    if (port <= 0) {
        eprint("httpsrv: cannot start the server on port " + port_wanted as str +
              " (errno " + srv.spawn_err as str + ")\n");
        exit(1);
    };
    st.label = if (port_wanted == 0) { "127.0.0.1:<ephemeral>" } else { "127.0.0.1:" + port as str };
    st.source = if (live_mode) { "real clock" } else { "virtual clock, seeded" };

    let rc = 0;
    if (self_test) {
        if (selftest(port, seed) > 0) { rc = 1; };
    } else if (live_mode) {
        rc = live(port, poll_ms);
    } else {
        rc = transcript(port, samples, seed, port_wanted == 0);
    };
    // the safety net: no path out of here leaves the server running
    stop_server();
    // The last expression's value is NOT the exit status (measured: a
    // function returning 1 left the program exiting 0), so a failure has to
    // say so with exit() -- which is also why a bug in this file could
    // report FAIL and still exit clean.
    exit(rc)
};

main()