#!/bin/bash
# Build a one-generation compiler from the self-upgrade commit with its three
# new host probes stubbed so an older packed release can compile it from source.
# Its own compiler and runtime still define y_os_system_certs, y_host_os and
# y_os_exe_path, so it can build HEAD unmodified.
set -euo pipefail
boot=$(realpath "$1")
out=$(realpath -m "$2")
cd "$(dirname "$0")/.."
stage=$(mktemp -d -t ycc-host.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
git archive 4ea3c04386c65d17217998b2bdc91c35422a91f4 src/y src/web | tar -x -C "$stage"
git -C "$stage" apply <<'PATCH'
--- a/src/y/std/x509.y
+++ b/src/y/std/x509.y
@@ -429,10 +429,10 @@
     if (!roots_read) {
         roots_read = true;
         let probe: [byte; 1] = [0; 1];
-        let need = os_call("y_os_system_certs", &probe[0], 0);
+        let need = -1;
         if (need > 0) {
             let buf = io.buffer(need);
-            let got = os_call("y_os_system_certs", &buf[0], need);
+            let got = -1;
             if (got > 0 && got <= need) {
                 heap { roots = parse_der_roots(buf, got); };
             };
--- a/src/y/host_linux.y
+++ b/src/y/host_linux.y
@@ -5,7 +5,7 @@
 ndef raw_exe_path(buf: *byte, cap: long) -> long = "y_os_exe_path";
 
 def is_arm() -> bool { y_host_machine() == 183 };
-def is_windows() -> bool { y_host_os() == 1 };
+def is_windows() -> bool { false };
 // The default target OS name remains "linux"; os_name() reports the actual host OS.
 def name() -> str { "linux" };
 def os_name() -> str { if (is_windows()) { "win" } else { "linux" } };
@@ -13,7 +13,7 @@
 
 def exe_path() -> str {
     let buf: [byte; 4096] = [0; 4096];
-    let n = raw_exe_path(&buf[0], 4096);
+    let n = 0;
     if (n <= 0) { "" } else { from_bytes(buf[0:n]) }
 };
 
PATCH
cd "$stage"
"$boot" --gc=always --std=source -o compiler src/y/ycc.y
./compiler --std-pack std.pack
cat compiler std.pack > "$out"
chmod +x "$out"
