// Measure cold scan, scope indexing and lookup over compiler sources.
// ./ycc run src/tools/lsp/test/request-cost.y
import io;
import scan from "../../../y/lsp/scan.y";
import scope from "../../../y/lsp/scope.y";
import nav from "../../../y/lsp/nav.y";
// `serve` rather than `import fs`: serve path-imports std/fs and flattens it, so a
// bare `import fs` beside it is a duplicate definition of every name fs exports.
import serve from "../../../y/lsp/serve.y";

foreach (f in ["src/y/tags.y", "src/y/lint.y", "src/y/types.y", "src/y/native.y"]) {
    let src = (if let { value: _v } = (fs.read_text(f)) { some(_v) } else { none })!;
    let bytes = len(src);
    let h0 = heap_used();
    let t0 = clock_us();
    let sps = scan.scan_full(src).spans;
    let t1 = clock_us();
    let h1 = heap_used();
    let idx = scope.index_src(src, f);
    let t2 = clock_us();
    let h2 = heap_used();
    // A completion is index + visible() over the decls at a position.
    let t3 = clock_us();
    let vis = nav.visible(idx, 100, 0);
    let t4 = clock_us();
    println(f + ": " + (bytes / 1000) as str + " KB, " + len(sps) as str + " spans, " +
          len(idx.decls) as str + " decls");
    println("   scan  " + ((t1 - t0) / 1000) as str + " ms  +" + ((h1 - h0) / 1024) as str + " KB");
    println("   index " + ((t2 - t1) / 1000) as str + " ms  +" + ((h2 - h1) / 1024) as str + " KB");
    println("   visible() " + (t4 - t3) as str + " us  " + len(vis) as str + " names");

};
