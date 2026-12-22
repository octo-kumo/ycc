// Declaration names and defaults are not part of structural function types.
// Register them by resolved binding, before renaming any calls in its scope.
// Methods use the same table once the checker has selected a declaration.
import tags from "./tags.y";
import parser from "./parser.y";

type Dfl = { name: str, params: [str], vals: [Node] };
let arg_signatures: [Dfl] = [];
let arg_index = parser.nameix_new(8);
// Groups are keyed by lexical binding. Delay named-argument reordering
// and default insertion until the checker has chosen one signature.
let overloads: {str => [str]} = {};
def overload_group(key: str, members: [str]) -> void { overloads[key] = members }
def overloaded(name: str) -> bool { len(overloads) > 0 && name in overloads }
def alternatives(name: str) -> [str] { overloads[name]! }
def add_overload(group: str, member: str) -> void {
    if !(group in overloads) { overloads[group] = [group] }
    let members = overloads[group]!;
    members += member
}
def arg_signature(name: str) -> Dfl {
    let at = parser.nameix_get(arg_index, name);
    if at >= 0 { return arg_signatures[at] }
    { name, params: [], vals: [] }
}
let arg_editor = false;
let arg_hints: { long => str } = {};

def arg_hint(line: long, col: long) -> str {
    arg_hints[line * 65536 + col] ?? ""
};
let arg_labels: { long => [long] } = {};
let arg_label_sites: { long => bool } = {};
let arg_no_sites: [long] = [];

def arg_begin(imports: [Dfl], editor: bool) -> void {
    overloads = {};
    arg_index = parser.nameix_new(64);
    arg_signatures = [];
    arg_editor = editor;
    if editor { arg_hints = {} }
    arg_labels = {};
    arg_label_sites = {};
    foreach (d in imports) { arg_register(d); };
};

def arg_register(d: Dfl) -> void {
    parser.nameix_put(arg_index, d.name, len(arg_signatures));
    arg_signatures += d;
};

// Editor positions in parameter order. The receiver and defaults have no label.
def arg_sites(node: Call) -> [long] {
    let key = node.line * 65536 + node.col;
    if (key in arg_labels) { return arg_labels[key]!; };
    arg_no_sites
};

def arg_is_label(line: long, col: long) -> bool {
    (line * 65536 + col) in arg_label_sites
};

def arg_value(value: Node, line: long, col: long) -> Node {
    { eid: 0, k: K.call, callee: { eid: 0, k: K.id, v: "some", line: line, col: col }, args: [value], names: [], order: [], line: line, col: col }
};

def arg_default(value: Node, line: long, col: long) -> Node {
    if (value.k == K.optarg) { return { eid: 0, k: K.id, v: "none", line: line, col: col }; };
    value
};

// Positional calls retain the usual arity diagnostic. The argument array is
// fresh from the renamer (or the method lowering), never the parser's array.
def arg_positional(node: Call, vals: [Node]) -> Node {
    let args = node.args;
    for i in 0..len(vals) {
        if (i < len(args)) {
            if (vals[i].k == K.optarg) { args[i] = arg_value(args[i], node.line, node.col); };
        } else if (vals[i].k == K.void) {
            return node;
        };
    };
    for i in len(args)..len(vals) { args += arg_default(vals[i], node.line, node.col); };
    node
};

def bind_parameters(node: Call, params: [str], vals: [Node]) -> Node {
    if (len(node.names) == 0) { return arg_positional(node, vals); };
    let slots: [long] = [];
    let order: [long] = [];
    let sites: [long] = [];
    for i in 0..len(params) {
        slots += -1;
        if (arg_editor) { sites += 0; };
    };
    let named = 0;
    let reordered = false;
    for i in 0..len(node.args) {
        if (node.args[i].k == K.err) { return node.args[i]; };
        let label = node.names[i];
        let slot = i;
        if (label != "") {
            let site = node.order[named];
            named++;
            slot = 0;
            while (slot < len(params) && params[slot] != label) { slot++; };
            let msg = "";
            if (slot == len(params)) {
                msg = "unknown named argument '" + label + "'";
            } else if (slots[slot] >= 0) {
                msg = if (node.names[slots[slot]] == "") { "argument '" + label + "' already supplied by position" }
                    else { "repeated named argument '" + label + "'" };
            };
            if (msg != "") { return { eid: 0, k: K.err, msg: msg, line: site / 65536, col: site % 65536 }; };
            if (arg_editor) {
                sites[slot] = site;
                arg_label_sites[site] = true;
            };
        } else if (slot >= len(params)) {
            return { eid: 0, k: K.err, msg: "too many positional arguments", line: node.args[i].line, col: node.args[i].col };
        };
        slots[slot] = i;
        order += slot;
        if (slot != i) { reordered = true; };
    };
    let args: [Node] = [];
    for i in 0..len(params) {
        let source = slots[i];
        if (source < 0) {
            if (i >= len(vals) || vals[i].k == K.void) {
                return { eid: 0, k: K.err, msg: "missing required argument '" + params[i] + "'", line: node.line, col: node.col };
            };
            order += i;
            args += arg_default(vals[i], node.line, node.col);
        } else {
            let value = node.args[source];
            if (i < len(vals) && vals[i].k == K.optarg) { value = arg_value(value, node.line, node.col); };
            args += value;
        };
    };
    if (arg_editor) { arg_labels[node.line * 65536 + node.col] = sites; };
    if (!reordered) { order = []; };
    let call: Call = {...node, args: args, names: [], order: order};
    call
};

def bind_call(node: Call, name: str) -> Node {
    let at = parser.nameix_get(arg_index, name);
    if (at >= 0) {
        let d = arg_signatures[at];
        // A literal carries no name of its own. Record the parameter
        // before defaults are inserted or arguments are reordered.
        if arg_editor {
            for i in 0..len(node.args) {
                if i >= len(d.params) || (i < len(node.names) && node.names[i] != "") { break }
                let a = node.args[i];
                if a.k in [K.num, K.bool, K.str, K.char, K.bigint] {
                    arg_hints[a.line * 65536 + a.col] = d.params[i]
                }
            }
        }
        if (len(node.names) == 0 && len(d.vals) == 0) { return node; };
        return bind_parameters(node, d.params, d.vals);
    };
    if (len(node.names) > 0) {
        let site = node.order[0];
        return { eid: 0, k: K.err, msg: "named arguments require a declaration with parameter names", line: site / 65536, col: site % 65536 };
    };
    node
};

export { overload_group, overloaded, alternatives, add_overload, arg_signature, arg_hint, arg_begin, arg_register, bind_call, bind_parameters, arg_sites, arg_is_label, Dfl };
