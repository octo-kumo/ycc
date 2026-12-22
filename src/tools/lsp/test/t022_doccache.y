// A document owns its analysis, including a cached failure.
import serve from "../../../y/lsp/serve.y";

let st = serve.server_state(".", "", 0);
let uri = "file:///cache.y";
serve.doc_put(st, uri, "cache.y", "let answer = 42;", 1);
let first = serve.doc_get(st, uri)!;
println("unanalysed: " + !first.analysis.ready as str);
println("valid index: " + is_some(serve.xref_of(st, first)) as str);
println("cached: " + first.analysis.ready as str);
serve.doc_put(st, uri, "cache.y", "let unfinished = \"", 2);
let second = serve.doc_get(st, uri)!;
println("new version unanalysed: " + !second.analysis.ready as str);
println("bad index: " + !is_some(serve.xref_of(st, second)) as str);
println("bad index again: " + !is_some(serve.xref_of(st, second)) as str);
println("failure cached: " + second.analysis.ready as str);
println("old version retained: " + is_some(first.analysis.index) as str);
serve.doc_drop(st, uri);
println("closed: " + (!serve.doc_has(st, uri) && !is_some(serve.doc_get(st, uri))) as str);
serve.doc_put(st, uri, "cache.y", "let reopened = 7;", 2);
let third = serve.doc_get(st, uri)!;
println("reopened unanalysed: " + !third.analysis.ready as str);
println("reopened index: " + is_some(serve.xref_of(st, third)) as str);
