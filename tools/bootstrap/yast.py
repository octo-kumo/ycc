"""Use Y's parser and renamer, rather than reimplementing the language in Python."""
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]


def exporter_source():
    source = (ROOT / 'src/y/parser.y').read_text()
    records = dict(re.findall(r'^type (\w+) = \{ (.*?) \};', source, re.M))
    unions = dict(re.findall(r'^type (\w+) = (\w+(?: \| \w+)+);', source, re.M))
    shapes = re.findall(r'^    "([^"]+)",', (ROOT / 'src/y/ast_schema.y').read_text(), re.M)
    node_members = []
    for shape in shapes:
        name, *fields = shape.split()
        node_members.append(name)
        records[name] = 'k: long, line: long, col: long' + ''.join(', ' + f.replace(':', ': ') for f in fields)
    unions['Node'] = ' | '.join(node_members)
    type_members = []
    for shape in re.findall(r'^    "([^"]+)",', (ROOT / 'src/y/type_schema.y').read_text(), re.M):
        name, *fields = shape.split()
        type_members.append(name)
        if name != 'Err':
            records[name] = 'k: long' + ''.join(', ' + f.replace(':', ': ') for f in fields)
    unions['Type'] = ' | '.join(type_members)
    required = {'Node', 'Type'}
    pending = list(required)
    while pending:
        name = pending.pop()
        if name in unions:
            children = unions[name].split(' | ')
        else:
            children = re.findall(r': (?:\[)?(\w+)', records[name])
        for child in children:
            if child not in {'long', 'str', 'bool'} and child not in required:
                required.add(child)
                pending.append(child)
    code = [f'import parser from "{ROOT}/src/y/parser.y";',
            f'import resolver from "{ROOT}/src/y/rename.y";',
            f'import nativelib from "{ROOT}/src/y/native.y";',
            f'import meta from "{ROOT}/src/y/meta.y";',
            f'import facts from "{ROOT}/src/y/checked.y";',
            f'import checked from "{ROOT}/src/y/types.y";', 'import json;', 'import fs;', 'import io;', 'let cu = facts.checked_new(0);',
            'def quoted(s: str) -> str { "\\\"" + json.escape(s) + "\\\"" };']

    def encode(expr, typ):
        if typ == 'str':
            return f'quoted({expr})'
        if typ in {'long', 'bool'}:
            return f'({expr} as str)'
        if typ.startswith('['):
            return f'array_{typ[1:-1]}({expr})'
        return f'dump_{typ}({expr})'

    arrays = set()
    for name in sorted(required):
        if name == 'Type':
            # Renamed recursive aliases have back-links. C's boxed prototype
            # does not need expanded layouts; never serialize those cycles.
            code.append('''def dump_Type(v: Type) -> str {
                v = checked.unfold(v);
                let out = "{\\\"k\\\":" + (v.k as str) + ",\\\"tag\\\":" + quoted(ktag(v.k));
                if (v.k == K.tint) {
                    let t = v as TInt;
                    out += ",\\\"w\\\":" + (t.w as str) + ",\\\"sg\\\":" + (t.sg as str);
                };
                if (v.k == K.tptr) {
                    let elem = checked.unfold((v as TPtr).to);
                    if (elem.k in [K.tint, K.tbyte, K.tlong]) {
                        out += ",\\\"of\\\":" + dump_Type(elem);
                    };
                };
                if (v.k == K.tmap) {
                    out += ",\\\"key\\\":" + quoted(ktag(checked.unfold((v as TMap).key).k));
                };
                if (v.k == K.tarr || v.k == K.tarrfix || v.k == K.topt) {
                    let elem = if (v.k == K.tarrfix) { (v as TFix).of } else { (v as TOf).of };
                    if (v.k != K.topt) { out += ",\\\"element\\\":" + quoted(ktag(elem.k)); };
                    if (elem.k == K.tint) { out += ",\\\"of\\\":" + dump_Type(elem); };
                };
                if (v.k == K.trec || v.k == K.tpat) {
                    let names: [str] = [];
                    if (v.k == K.trec) { let r = v as TRec; foreach (f in r.fields) { names += f.name; }; }
                    else { let r = v as TPat; names = r.names; };
                    out += ",\\\"fields\\\":" + array_str(names);
                };
                out + "}"
            };
            def dump_member(u: Type) -> str {
                let text = dump_Type(u);
                if (u.k != K.trec) { return text; };
                let r = u as TRec;
                let tags = r.fields.map((f) => ktag(checked.unfold(f.typ).k));
                text[:len(text)-1] + ",\\\"field_tags\\\":" + array_str(tags) + "}"
            };
            def dump_target(n: Narrow) -> str {
                let u = checked.unfold(n.typ);
                let text = dump_member(u);
                if (u.k == K.tunion) {
                    let ms = checked.members(u).map((m) => dump_member(m));
                    return text[:len(text)-1] + ",\\\"members\\\":[" + join(ms, ",") + "]}";
                };
                if (n.k == K.convert && u.k == K.tstr) {
                    let s = checked.unfold(facts.checked_type(cu, n.e));
                    if (s.k == K.tunion && checked.members(s).some((m) => m.k == K.tstr)) {
                        return text[:len(text)-1] + ",\\\"member\\\":true}";
                    };
                };
                text
            };''')
        elif name in unions:
            arms = ',\n'.join(f'{part} v => dump_{part}(v)' for part in unions[name].split(' | '))
            if name == 'Node':
                code.append(f'def dump_Node(v: Node) -> str {{ let text = match v {{ {arms} }}; text[:len(text)-1] + ",\\\"inferred\\\":" + dump_Type(facts.checked_type(cu, v)) + "}}" }};')
            else:
                code.append(f'def dump_{name}(v: {name}) -> str {{ match v {{ {arms} }} }};')
        else:
            fields = re.findall(r'(\w+): (\[\w+\]|\w+)', records[name])
            expressions = []
            for key, typ in fields:
                if typ.startswith('['):
                    arrays.add(typ[1:-1])
                # Only explicit targets need union alternatives. Expanding every
                # inferred Node or Type would repeat the entire schema per use.
                value = 'dump_target(v)' if (name, key) == ('Narrow', 'typ') else encode('v.' + key, typ)
                expressions += [json.dumps(json.dumps(key) + ':'), value]
            if any(key == 'k' for key, _ in fields):
                expressions += [json.dumps('"tag":'), 'quoted(ktag(v.k))']
            # Put separators between fields, not between a key and its value.
            pairs = [expressions[i] + ' + ' + expressions[i+1] for i in range(0, len(expressions), 2)]
            code.append(f'def dump_{name}(v: {name}) -> str {{ "{{" + ' + ' + "," + '.join(pairs) + ' + "}" };')
    for typ in sorted(arrays):
        code.append(f'''def array_{typ}(xs: [{typ}]) -> str {{
            let out = "["; let sep = "";
            foreach (v in xs) {{ out += sep + {encode('v', typ)}; sep = ","; }};
            out + "]"
        }};''')
    code += ['let args = argv();', 'let text = (fs.read_text(args[1]) as { value: str }).value;',
             'meta.meta_begin();',
             'let nr = nativelib.native_resolve_x(text, args[2], 0, args[1]);',
             'let units = nativelib.std_units(nr.std, "", none);',
             # Compiling std resets the active import scopes. Install the
             # source's scopes last so qualified names bypass local shadows.
             'let parsed = nativelib.parse_resolved(lexer.tokenize(nr.src), nr);',
             'let ext = nativelib.unit_externs(units, nr.std, [], nr.pkgs);',
             'nativelib.unit_prep(ext);',
             'let stripped = nativelib.strip_ns(parsed, nr.imports) as Block;',
             'resolver.rn_set_unit("");',
             'let tree = resolver.rename_program_x(stripped, ext.dfl, nr.origin.file, nr.origin.mods, nr.imports, ext.pkgs);',
             'let numbered = facts.assign_eids(tree);',
             'tree = numbered.ast;',
             'let result = checked.check_unit(tree, ext.ext, numbered.max_eid);',
             'cu = result.checked;',
             'let errors = result.errors;',
             'if (len(errors) > 0) { foreach (e in errors) { eprint(e.msg); }; exit(1); };',
             'if (len(checked.builtin_definitions()) > 0) { tree.stmts = checked.builtin_definitions() + tree.stmts; };',
             'let root: Node = tree;',
             'print(dump_Node(root));']
    # lexer is imported explicitly: parser's path import only supplies types.
    code.insert(1, f'import lexer from "{ROOT}/src/y/lexer.y";')
    return '\n'.join(code) + '\n'


def dump_ast(compiler, source, scratch):
    executable = scratch / 'dump'
    if not executable.exists():
        helper = scratch / 'dump.y'
        helper.write_text(exporter_source())
        subprocess.run([str(compiler), '--gc=auto', '-o', str(executable), str(helper)],
                       stdin=subprocess.DEVNULL, check=True, timeout=120)
    output = subprocess.run([str(executable), str(source.resolve()), str(source.resolve().parent)],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            check=True, timeout=120).stdout
    return json.loads(output.decode('utf-8','surrogateescape'))


def walk_ast(node):
    if isinstance(node, dict):
        yield node
        for child in node.values():
            yield from walk_ast(child)
    elif isinstance(node, list):
        for child in node:
            yield from walk_ast(child)


def link_std(compiler, tree, scratch):
    """Link just the Y helpers called by the package driver and diagnostics."""
    for module, names in [('crypto', ('sha256', 'hex')), ('path', ('dirname', 'join')),
                          ('json', ('escape', 'parse', 'stringify', 'obj', 'object', 'array',
                                    'as_arr', 'as_long', 'as_obj', 'as_str', 'boolean', 'field',
                                    'get_str', 'is_null', 'nul', 'num', 'str'))]:
        link_module(compiler, tree, scratch, module, names)


def link_module(compiler, tree, scratch, module, names):
    exports = {f'{module}.{name}' for name in names}
    used = {node['v'] for node in walk_ast(tree)
            if node.get('tag') == 'id' and node['v'] in exports}
    if not used:
        return
    library = dump_ast(compiler, ROOT / f'src/y/std/{module}.y', scratch)
    definitions = {node['name']: node for node in library['stmts'] if node['tag'] == 'decl'}
    external = {module + '.' + name.split('$')[0]: name for name in definitions}
    exported = {external[name]: name for name in used}
    selected = set(exported)
    pending = list(selected)
    while pending:
        for node in walk_ast(definitions[pending.pop()]):
            if node.get('tag') == 'id' and node['v'] in definitions and node['v'] not in selected:
                pending.append(node['v'])
                selected.add(node['v'])

    def own_name(name):
        # Lexical names have a numeric suffix. Preserve internal calls such as
        # heap$ and region$, which the C emitter recognizes by their spelling.
        return exported.get(name, module + '$' + name) if name.rpartition('$')[2].isdigit() else name

    existing = {node['name'] for node in tree['stmts'] if node.get('tag') == 'decl'}
    linked = [node for name, node in definitions.items()
              if name in selected and own_name(name) not in existing]
    for node in walk_ast(linked):
        tag = node.get('tag')
        if tag == 'id':
            node['v'] = own_name(node['v'])
        elif tag in {'decl', 'assign', 'forrange', 'foreach'}:
            node['name'] = own_name(node['name'])
        elif tag == 'func':
            node['params'] = [own_name(name) for name in node['params']]
    tree['stmts'][:0] = linked
