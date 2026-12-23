// Self-upgrade from GitHub releases (octo-kumo/ycc).
import hostos from "./host_linux.y";
import ver from "./version.y";
import crypto;
import fs;
import http;
import io;
import process;

export {
    REPO, LATEST_URL, DOWNLOAD_BASE, MAX_SUMS_BYTES, MAX_BINARY_BYTES,
    asset_name, valid_tag, parse_redirect_tag, parse_sha256sums,
    valid_binary_magic, sibling_path, upgrade_main
};

const REPO = "octo-kumo/ycc";
const LATEST_URL = "https://github.com/octo-kumo/ycc/releases/latest";
const DOWNLOAD_BASE = "https://github.com/octo-kumo/ycc/releases/download/";
const MAX_SUMS_BYTES = 65536;
const MAX_BINARY_BYTES = 67108864;

def upgrade_usage() -> void {
    print("Usage: ycc upgrade [--check] [--tag=TAG] [--force]\n");
    print("\n");
    print("Upgrade this ycc binary in place from GitHub releases (" + REPO + ").\n");
    print("\n");
    print("  --check              check for an update without modifying this binary\n");
    print("  --tag=TAG            install a specific release tag (e.g. v0.1.11)\n");
    print("  --force              reinstall even if the installed binary already matches\n");
    print("  -h, --help           show this help\n");
};

def upgrade_fail(msg: str) -> long {
    eprint("ycc upgrade: " + msg + "\n");
    1
};

def fmt_io_err(err: io.Error) -> str {
    err.operation + " (code " + (err.code as str) + ")"
};

def asset_name(os: str, arch: str) -> str {
    if (os == "win" && arch == "x64") { "ycc.exe" }
    else if (os == "linux" && arch == "x64") { "ycc" }
    else if (os == "linux" && arch == "aarch64") { "ycc-aarch64" }
    else { "" }
};

def is_ascii_digit(c: long) -> bool {
    c >= '0' && c <= '9'
};

def is_tag_char(c: long) -> bool {
    (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || is_ascii_digit(c)
        || c == '.' || c == '_' || c == '-'
};

def valid_tag(tag: str) -> bool {
    let n = len(tag);
    if (n == 0 || n > 64) { return false; };
    if (tag[0] != 'v' && !is_ascii_digit(tag[0])) { return false; };
    if (tag.contains("..")) { return false; };
    for i in 0..n {
        if (!is_tag_char(tag[i])) { return false; };
    };
    true
};

def parse_redirect_tag(location: str) -> str {
    let s = location;
    let q = index_of(s, "?");
    if (q >= 0) { s = s[:q]; };
    let h = index_of(s, "#");
    if (h >= 0) { s = s[:h]; };
    while (len(s) > 0 && s[len(s) - 1] == '/') {
        s = s[:len(s) - 1];
    };
    let marker = "/releases/tag/";
    let idx = last_index_of(s, marker);
    if (idx < 0) { return ""; };
    let tag = s[idx + len(marker):];
    if (valid_tag(tag)) { tag } else { "" }
};

def is_hex_sha256(s: str) -> bool {
    if (len(s) != 64) { return false; };
    for i in 0..64 {
        let c = s[i];
        let ok = is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!ok) { return false; };
    };
    true
};

def parse_sha256sums(text: str, asset: str) -> str {
    let lines = split(text, "\n");
    for i in 0..len(lines) {
        let line = lines[i];
        if (len(line) > 0 && line[len(line) - 1] == '\r') {
            line = line[:len(line) - 1];
        };
        let n = len(line);
        if (n < 66) { continue; };
        let digest = line[:64];
        if (!is_hex_sha256(digest)) { continue; };
        let j = 64;
        if (line[j] != ' ' && line[j] != '\t') { continue; };
        while (j < n && (line[j] == ' ' || line[j] == '\t')) { j++; };
        if (j < n && line[j] == '*') { j++; };
        let name = line[j:];
        if (name == asset) { return digest.lower(); };
    };
    ""
};

def valid_binary_magic(data: [byte], is_win: bool) -> bool {
    if (len(data) < 64) { return false; };
    if (is_win) {
        data[0] == 77 && data[1] == 90
    } else {
        data[0] == 127 && data[1] == 69 && data[2] == 76 && data[3] == 70
    }
};

def sibling_path(exe_path: str, suffix: str) -> str {
    exe_path + suffix
};

def temp_suffix() -> str {
    match crypto.random_bytes(4) {
        { value: r } => ".upgrade-" + crypto.hex(r) + ".tmp",
        { error: _ } => ".upgrade-" + (clock_us() as str) + ".tmp"
    }
};

def resolve_latest_tag() -> Result<str, str> {
    let raw = http.get(LATEST_URL, { redirects: 0, timeout: 20 });
    match raw {
        { error: e } => { error: "failed to check latest release: " + fmt_io_err(e) },
        { value: res } => {
            let status = res.status;
            let loc = res.headers["location"];
            res.discard();
            let is_redir = status == 301 || status == 302 || status == 303 || status == 307 || status == 308;
            if (!is_redir) {
                return { error: "expected redirect from latest release URL, got HTTP " + (status as str) };
            };
            if (loc == none) {
                return { error: "latest release redirect is missing Location header" };
            };
            let tag = parse_redirect_tag(loc!);
            if (len(tag) == 0) {
                return { error: "could not parse release tag from redirect: " + loc! };
            };
            { value: tag }
        }
    }
};

def fetch_expected_sha256(tag: str, asset: str) -> Result<[byte], str> {
    let url = DOWNLOAD_BASE + tag + "/SHA256SUMS";
    let raw = http.get(url, { timeout: 30 });
    match raw {
        { error: e } => { error: "failed to download SHA256SUMS: " + fmt_io_err(e) },
        { value: res } => {
            if (res.status != 200) {
                let st = res.status;
                res.discard();
                return { error: "SHA256SUMS download returned HTTP " + (st as str) };
            };
            let text_res = res.text(MAX_SUMS_BYTES);
            match text_res {
                { error: e } => { error: "failed to read SHA256SUMS: " + fmt_io_err(e) },
                { value: text } => {
                    let hex = parse_sha256sums(text, asset);
                    if (len(hex) == 0) {
                        return { error: "no valid SHA-256 entry for '" + asset + "' in SHA256SUMS for " + tag };
                    };
                    let digest = crypto.unhex(hex);
                    if (len(digest) != 32) {
                        return { error: "invalid decoded SHA-256 length for '" + asset + "'" };
                    };
                    { value: digest }
                }
            }
        }
    }
};

def write_temp_binary(path: str, data: [byte]) -> io.Error? {
    let raw = fs.create_new(path, 493);
    match raw {
        { error: e } => some(e),
        { value: f } => {
            let write_err: io.Error? = match f.write_all(data) {
                { value: _ } => none,
                { error: e } => some(e)
            };
            let close_err = f.close();
            if (write_err != none) {
                fs.remove_file(path);
                return write_err;
            };
            if (close_err != none) {
                fs.remove_file(path);
                return close_err;
            };
            none
        }
    }
};

def swap_binary(tmp: str, exe_path: str, is_win: bool) -> str {
    if (!is_win) {
        match fs.rename(tmp, exe_path) {
            none => "",
            some(e) => {
                fs.remove_file(tmp);
                "failed to replace executable: " + fmt_io_err(e)
            }
        }
    } else {
        let old = sibling_path(exe_path, ".old");
        fs.remove_file(old);
        match fs.rename(exe_path, old) {
            some(e) => {
                fs.remove_file(tmp);
                "failed to move current executable aside: " + fmt_io_err(e)
            },
            none => match fs.rename(tmp, exe_path) {
                none => "",
                some(e) => {
                    fs.rename(old, exe_path);
                    fs.remove_file(tmp);
                    "failed to install new executable (rolled back): " + fmt_io_err(e)
                }
            }
        }
    }
};

type UpgradeArgs = { check: bool, force: bool, help: bool, tag: str, err: str };

def parse_upgrade_args(args: [str]) -> UpgradeArgs {
    let check = false;
    let force = false;
    let help = false;
    let tag = "";
    let i = 0;
    let n = len(args);
    while (i < n) {
        let a = args[i];
        if (a == "-h" || a == "--help") {
            help = true;
        } else if (a == "--check") {
            check = true;
        } else if (a == "--force") {
            force = true;
        } else if (a.starts_with("--tag=")) {
            tag = a[6:];
            if (len(tag) == 0) {
                return { check: false, force: false, help: false, tag: "", err: "--tag needs a release tag" };
            };
        } else if (a == "--tag") {
            if (i + 1 >= n) {
                return { check: false, force: false, help: false, tag: "", err: "--tag needs a release tag" };
            };
            i++;
            tag = args[i];
        } else if (a.starts_with("-")) {
            return { check: false, force: false, help: false, tag: "", err: "unknown option '" + a + "'" };
        } else {
            return { check: false, force: false, help: false, tag: "", err: "unexpected argument '" + a + "'" };
        };
        i++;
    };
    { check: check, force: force, help: help, tag: tag, err: "" }
};

def download_binary(tag: str, asset: str) -> Result<[byte], str> {
    let url = DOWNLOAD_BASE + tag + "/" + asset;
    let raw = http.get(url, { timeout: 120 });
    match raw {
        { error: e } => { error: "failed to download release binary: " + fmt_io_err(e) },
        { value: res } => {
            if (res.status != 200) {
                let st = res.status;
                res.discard();
                return { error: "release download returned HTTP " + (st as str) };
            };
            match res.read(MAX_BINARY_BYTES) {
                { error: e } => { error: "failed to read release binary: " + fmt_io_err(e) },
                { value: b } => { value: b }
            }
        }
    }
};

def upgrade_main(args: [str]) -> long {
    let ua = parse_upgrade_args(args);
    if (len(ua.err) > 0) { return upgrade_fail(ua.err); };
    if (ua.help) { upgrade_usage(); return 0; };
    if (len(ua.tag) > 0 && !valid_tag(ua.tag)) {
        return upgrade_fail("invalid release tag '" + ua.tag + "'");
    };

    let os = hostos.os_name();
    let arch = hostos.arch();
    let is_win = hostos.is_windows();
    let asset = asset_name(os, arch);
    if (len(asset) == 0) {
        return upgrade_fail("unsupported platform: " + os + "/" + arch);
    };

    let exe_path = hostos.exe_path();
    if (len(exe_path) == 0) {
        return upgrade_fail("could not determine path of current executable");
    };

    if (is_win) {
        fs.remove_file(sibling_path(exe_path, ".old"));
    };

    let tag = ua.tag;
    if (len(tag) == 0) {
        match resolve_latest_tag() {
            { value: t } => { tag = t; },
            { error: e } => { return upgrade_fail(e); }
        };
    };

    let expected: [byte] = [];
    match fetch_expected_sha256(tag, asset) {
        { value: d } => { expected = d; },
        { error: e } => { return upgrade_fail(e); }
    };

    let current_ver = ver.version();
    let matches_current = false;
    match fs.read(exe_path, MAX_BINARY_BYTES) {
        { value: local_bytes } => {
            matches_current = crypto.bytes_eq(crypto.sha256(local_bytes), expected);
        },
        { error: _ } => {
            matches_current = false;
        }
    };

    if (matches_current && !ua.force) {
        print("ycc is already up to date (" + tag + ")\n");
        return 0;
    };

    if (ua.check) {
        print("update available: " + current_ver + " -> " + tag + " (" + asset + ")\n");
        return 0;
    };

    print("downloading " + asset + " (" + tag + ")...\n");
    let data: [byte] = [];
    match download_binary(tag, asset) {
        { value: b } => { data = b; },
        { error: e } => { return upgrade_fail(e); }
    };

    if (!valid_binary_magic(data, is_win)) {
        return upgrade_fail("downloaded file does not have a valid executable header for " + os);
    };
    let actual = crypto.sha256(data);
    if (!crypto.bytes_eq(actual, expected)) {
        return upgrade_fail("SHA-256 verification failed for " + asset + " (" + tag + ")");
    };

    let tmp = sibling_path(exe_path, temp_suffix());
    match write_temp_binary(tmp, data) {
        some(e) => { return upgrade_fail("failed to write temporary binary '" + tmp + "': " + fmt_io_err(e)); },
        none => {}
    };

    let smoke = process.command(tmp, ["-h"]).run();
    match smoke {
        { value: st } => {
            if (st.code != 0) {
                fs.remove_file(tmp);
                return upgrade_fail("downloaded binary failed self-check (exit " + (st.code as str) + ")");
            };
        },
        { error: e } => {
            fs.remove_file(tmp);
            return upgrade_fail("failed to run downloaded binary for self-check: " + fmt_io_err(e));
        }
    };

    let swap_err = swap_binary(tmp, exe_path, is_win);
    if (len(swap_err) > 0) {
        return upgrade_fail(swap_err);
    };

    print("upgraded ycc: " + current_ver + " -> " + tag + " (" + exe_path + ")\n");
    0
};
