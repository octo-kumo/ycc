// One enum in scalar fields and map keys, and one record under three paths.
import std.json as J;

enum Flag { A, B, C, D, E, F, G, H, I, J, K, L, M }
type Tree = { n: long, kids: [Tree] }
type Item = {
    flag: Flag, counts: { Flag => byte }, active: bool, tree?: Tree,
    description?: str, previous?: Flag, size?: long, notes?: str
}
type Batch = { rows: [Item], named: { str => Item }, spare: Item }

def show(doc: J.Val) -> void {
    match J.decode<Batch>(doc) {
        { value } => {
            println(value.rows[0].previous!.name(), " ", value.spare.active, " ", value.named["key"]!.counts[Flag.M]!)
            match J.decode<Batch>(J.encode(value)) {
                { value: copy } => println(J.stringify(copy) == J.stringify(value)),
                { error } => println(error)
            }
        },
        { error } => println(error.path, " expected ", error.expected)
    }
}

// Reuse collection loops without reusing their storage or the caller's
// error path. Equal record shapes can still have different field orders.
type Counts = { a: long, b: long, c: long, d: long, e: long, f: long, g: long, h: long }
type Other = { h: long, g: long, f: long, e: long, d: long, c: long, b: long, a: long }
type Tables = { left: { Flag => long }, right: { Flag => long }, first: [Counts], second: [Counts], last: [Other] }

def tables(doc: J.Val) -> void {
    match J.decode<Tables>(doc) {
        { value } => {
            assert value.first[0].a == 0 && value.first[0].h == -7
            assert J.same(J.encode(value), doc)
            value.left[Flag.A] = 2
            value.first[0].h = 3
            assert value.right[Flag.A]! == 1 && value.second[0].h == -7
        },
        { error } => println(error.path, " expected ", error.expected)
    }
}

// Scalar groups before and after a child must fail in declaration order.
// A large unit enum shares its lookup with map keys, not with payload cases.
enum Tone { A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q }
enum Label { Empty, Note { n: long = -3, tone: Tone = Tone.B } }
type Detail = { error: str, value: long }
type Row = {
    tone: Tone, enabled: bool, scale: float, name: str, detail: Detail,
    counts: Counts, totals: { Tone => long }, label: Label, extra?: Tone,
    last: Tone, active: bool, weight: float, note: str
}

def rows(doc: J.Val, path = "", expected = "") -> void {
    match J.decode<[Row]>(doc) {
        { value } => {
            assert path == ""
            let r = value[0]
            assert r.tone == Tone.A && !r.enabled && r.scale == 0.0 && r.name == ""
            assert r.detail.error == "" && r.detail.value == 0 && r.extra == none
            assert r.totals[Tone.I]! == 4 && r.last == Tone.Q
            assert !r.active && r.weight == -1.5 && r.note == ""
            let encoded = J.encode(r)
            assert encoded.label!.Note!.n!.as_long()! == -3
            assert encoded.label!.Note!.tone!.as_str()! == "B"
            assert encoded.last!.as_str()! == "Q" && encoded.totals!.I!.as_long()! == 4
        },
        { error } => {
            assert error.path == path, error.path
            assert error.expected == expected, error.expected
        }
    }
}

def run() -> long {
    let item = json{ flag: "A", previous: "M", counts: { M: 255 }, active: false }
    show(json{ rows: [item], named: { key: item }, spare: item })
    show(json{})
    show(json{ rows: [item, { flag: "M", counts: { A: 256 } }] })
    show(json{ rows: [], named: { key: { flag: "M", counts: {}, active: true, tree: { n: 0, kids: [{ kids: [] }] } } } })
    show(json{ rows: [], named: { key: { flag: "M", counts: { Other: 0 } } } })
    show(json{ rows: [], named: {}, spare: { flag: "M", counts: {} } })
    show(json{ rows: [], named: {}, spare: {} })
    show(json{ rows: [], named: {}, spare: false })
    let row = json{ a: 0, b: 1, c: 2, d: 3, e: 4, f: 5, g: 6, h: -7 }
    tables(json{ left: { A: 1 }, right: { A: 1 }, first: [row], second: [row], last: [] })
    tables(json{ left: {}, right: { B: false }, first: false })
    tables(json{ left: {}, right: {}, first: [row], second: [row, { a: null, b: false }] })
    tables(json{ left: {}, right: {}, first: [], second: [], last: [{}] })
    let forms = "\"A\", \"B\", \"C\", \"D\", \"E\", \"F\", \"G\", \"H\", \"I\", \"J\", \"K\" or 6 more"
    let data = json[{
        tone: "A", enabled: false, scale: 0, name: "", detail: { error: "", value: 0 },
        counts: row, totals: { I: 4 }, label: "Note", last: "Q", active: false, weight: -1.5, note: ""
    }]
    rows(data)
    rows(json[false], "$[0]", "Row")
    rows(json[{}], "$[0].tone", "Tone")
    rows(json[{ tone: null }], "$[0].tone", forms)
    rows(json[{ tone: "Q", enabled: false, scale: "1", name: 4 }], "$[0].scale", "float")
    rows(json[{ tone: "I", enabled: false, scale: 1, name: "", detail: { error: "" } }], "$[0].detail.value", "long")
    let fields = data[0]!.as_obj()!
    fields["note"] = J.nul()
    rows(data, "$[0].note", "str")
    fields["last"] = J.str("q")
    rows(data, "$[0].last", forms)
    fields["totals"] = json{ Z: 1 }
    rows(data, "$[0].totals.Z", "a key " + forms)
    fields["enabled"] = J.num(0)
    rows(data, "$[0].enabled", "bool")
    0
}
region { exit(run()); }
