// A cleanup runs in its declaring frame. A jump can leave a loop inside it,
// but cannot abandon the rest of the unwinding already in progress. Labels
// are absolute loop depths by the time the parser hands us the body.
import tags from "./tags.y";
import node_schema from "./ast_nodes.y";

def cleanup_jump(n: Node, base: long, loops: long) -> Node {
    let k = n.k;
    if (k == K.func || k == K.err) { return n; };
    let word = "";
    if (k == K.ret) { word = "return"; }
    else if (k == K.un) {
        let u = n as Un;
        if (u.op == "defer") { return n; }; // checked at its own site
        if (u.op == "try") { word = "try"; };
    } else if (k == K.kw_break || k == K.kw_continue) {
        let jump = n as Leaf;
        if (loops == 0 || (jump.v != "" && (jump.v to long)! < base)) {
            word = k == K.kw_break ? "break" : "continue";
        };
    };
    if (word != "") {
        return { eid: 0, k: K.err, msg: "'" + word + "' cannot leave a deferred action", line: n.line, col: n.col };
    };
    let body = n;
    if (k == K.kw_while) { let w = n as While; body = w.body; }
    else if (k == K.kw_for) { let f = n as For; body = f.body; }
    else if (k == K.kw_foreach) { let f = n as Foreach; body = f.body; }
    else if (k == K.forrange) { let f = n as ForRange; body = f.body; };
    let found = n;
    nest++;
    if (nest > MAX_NEST) { too_deep("a deferred action", n.line, n.col); };
    node_each_child(n, (child: Node) => {
        if (found.k != K.err) {
            let checked = cleanup_jump(child, base, child == body ? loops + 1 : loops);
            if (checked.k == K.err) { found = checked; };
        };
    });
    nest--;
    found
};

export { cleanup_jump };
