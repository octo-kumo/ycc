#!/bin/bash
# Build a one-generation compiler from the last sources using puts and
# mandatory separators. Only its parser needs to understand the new calls
# and line breaks in the compiler sources. Its own runtime stays unchanged.
set -euo pipefail
boot=$(realpath "$1")
out=$(realpath -m "$2")
cd "$(dirname "$0")/.."
stage=$(mktemp -d -t ycc-print.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
git archive 1177851d28e79cd2cb25cc85af7421188d290427 src/y src/web | tar -x -C "$stage"
git -C "$stage" apply <<'PATCH'
--- a/src/y/parser.y
+++ b/src/y/parser.y
@@ -860,6 +860,9 @@
 // Default f-string fields and multi-argument print use the same conversion
 // as `value as str`. Only an explicit format spec needs the #fmt intrinsic.
 def mk_call(callee: Node, args: [Node], ln: long, cl: long) -> Node {
+    if (is_id_named(callee, "println")) { callee = { k: K.id, v: "print", line: ln, col: cl }; }
+    else if (is_id_named(callee, "print")) { callee = { k: K.id, v: "puts", line: ln, col: cl }; }
+    else if (is_id_named(callee, "eprint")) { callee = { k: K.id, v: "eputs", line: ln, col: cl }; };
     if (is_id_named(callee, "#fmt") && len(args) == 2 && args[1].k == K.str) {
         let spec = args[1] as Leaf;
         if (spec.v == "") { return str_cast(args[0], ln, cl); };
@@ -1997,7 +2000,7 @@
         pos + 1
     } else if (is_punct(toks, pos, "}") || tt(toks, pos) == K.eof) {
         pos
-    } else if (pos > start && is_punct(toks, pos - 1, "}")) {
+    } else if (pos > start && (is_punct(toks, pos - 1, "}") || tline(toks, pos) > tline(toks, pos - 1))) {
         pos
     } else {
         if (sn.k != K.err) { stmts += expect_err(toks, pos, "';'"); }
PATCH
cd "$stage"
"$boot" --gc=never -o compiler src/y/ycc.y
./compiler --std-pack std.pack
cat compiler std.pack > "$out"
chmod +x "$out"
