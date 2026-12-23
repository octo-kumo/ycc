// Generated code from the types of this file: type(T) and quotes in a meta block.
import reflect;

type Config = { host: str, port: long, tags: [str], inner: Inner };
type Inner = { on: bool };
enum Op(at: long = 0) { Add { l: long, r: long }, Neg { v: long }, Halt };
type Local = { q: long };
def shower(t: reflect.Type) -> str {
    let body = "";
    for f in t.fields {
        body += f.type.kind == "record"
            ? ${ out += "#{f.name}#: " + show(v.#{f.name}#); }$
            : ${ out += "#{f.name}#: " + v.#{f.name}# as str + "; "; }$;
    }
    ${ def show(v: #{t.name}#) -> str { let out = ""; #{body}# out }
    }$ + "\n"
}
def visitor(t: reflect.Type) -> str {
    let arms = t.cases.map(c => ${ #{c.name}# c => f"#{c.name}# {c.at}" }$);
    ${
        def eval(op: #{t.name}#) -> str {
            match op { #{ join(arms, ",\n") }# }
        }
        def r3_note() -> str { "note" }
    }$ + "\n"
}
#{ shower(type(Config)) + shower(type(Inner)) + visitor(type(Op)) }#
#{ ${ println(show({ host: "h", port: 1, tags: ["a"], inner: { on: true } }), eval({ l: 1, r: 2 } as Op.Add), r3_note()); }$ }#
