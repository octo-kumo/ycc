"""GNU99 emission from Y's renamed AST; unsupported forms fail explicitly."""
import re

BOX_TAG = {'tlong':'Y_LONG', 'tbyte':'Y_LONG', 'tint':'Y_LONG', 'tbool':'Y_BOOL',
           'tstr':'Y_STR', 'tfloat':'Y_FLOAT', 'tarr':'Y_ARR', 'tarrfix':'Y_ARR',
           'trec':'Y_REC', 'tmap':'Y_REC', 'tnone':'Y_NONE'}


def kind(node):
    return node['tag']


def int_width(typ):
    """Negative widths are signed. The boxed word carries the low 64 bits."""
    if typ.get('tag') == 'tbyte': return 8
    if typ.get('tag') == 'tlong': return -64
    if typ.get('tag') == 'tint': return typ['w'] * (-8 if typ['sg'] else 8)


def format_value(value, typ, concat=False):
    if concat and typ.get('tag') == 'tbyte': return f'ys_chr(yv_l({value}))'
    if typ.get('tag') == 'topt': typ = typ.get('of', {})
    if int_width(typ) == 64: return f'cg_u64_str({value})'
    if typ.get('element') == 'tbyte': return f'cg_bytes_str({value})'
    if typ.get('tag') == 'tfloat': value = f'cg_float_value({value})'
    return f'ys_tostring({value})'


def quote(s):
    # C octal escapes preserve arbitrary UTF-8 bytes and cannot swallow digits.
    return '"' + ''.join(chr(c) if 32 <= c < 127 and c not in (34, 92)
                         else '\\%03o' % c for c in s.encode('utf-8','surrogateescape')) + '"'


class Generator:
    def __init__(self):
        self.functions = []
        self.serial = 0
        self.types = {}
        self.shapes = {}
        self.variables = {}
        self.globals = set()
        self.captured = set()

    def bindings(self, tree):
        """Renamed identifiers are unique: only cross-function locals need cells."""
        owners = {}
        uses = []
        self.globals = {n['name'] for n in tree['stmts'] if kind(n) == 'decl'}

        def visit(node, owner=None):
            if isinstance(node, list):
                for child in node: visit(child, owner)
            elif isinstance(node, dict):
                tag = node.get('tag')
                if tag == 'func':
                    owner = id(node)
                    for name in node['params']: owners[name] = owner
                if tag in {'decl', 'forrange', 'foreach'}:
                    owners[node['name']] = owner
                if tag in {'id', 'assign'}:
                    uses.append((node['v'] if tag == 'id' else node['name'], owner))
                for child in node.values(): visit(child, owner)

        visit(tree)
        self.captured = {name for name, owner in uses
                         if name in owners and owners[name] != owner and name not in self.globals}
        self.variables = {name: 'cg_var_' + str(i) for i, name in enumerate(owners)
                          if name not in self.captured}

    def read(self, name):
        if name == 'self': return 'closure'
        return self.variables.get(name, f'cg_get(env,{quote(name)})')

    def store(self, name, value, define=False):
        if name in self.variables:
            return f'({self.variables[name]}={value})'
        return f'cg_{"define" if define else "set"}(env,{quote(name)},{value})'

    def local_declarations(self, node):
        names = []
        def visit(n):
            if isinstance(n, list):
                for child in n: visit(child)
            elif isinstance(n, dict) and n.get('tag') != 'func':
                if n.get('tag') in {'decl', 'forrange', 'foreach'}:
                    name = n['name']
                    if name in self.variables and name not in self.globals: names.append(name)
                for child in n.values(): visit(child)
        visit(node)
        return ''.join(f'Yv *{self.variables[name]}=NULL;' for name in names)

    def scope(self):
        return 'CgEnv *parent=env;CgEnv *env __attribute__((cleanup(cg_env_drop)))=cg_scope(parent);'

    def binary(self, op, a, b, left, right):
        if op in {'+', '-'} and 'tptr' in (left.get('tag'), right.get('tag')):
            if left.get('tag') != 'tptr':
                a, b, left, right = b, a, right, left
            width = int_width(left.get('of', {}))
            if not width:
                raise ValueError('unsupported pointer element in arithmetic')
            stride = abs(width) // 8
            if right.get('tag') == 'tptr':
                return f'yv_long((yv_l({a})-yv_l({b}))/{stride})'
            return f'yv_long((ylong)((uint64_t)yv_l({a}){op}(uint64_t)yv_l({b})*{stride}))'
        if op == 'in' and right.get('tag') == 'tmap':
            return f'yv_bool(yr_has({b},cg_map_key({a})))'
        if op == '+' and 'tstr' in (left.get('tag'), right.get('tag')):
            if left.get('tag') in {'tarr','tarrfix'}: return f'ya_push(ya_slice({a},0,yv_len({a})),{b})'
            if right.get('tag') in {'tarr','tarrfix'}: return f'cg_append(yav(1,{a}),{b})'
            return f'ys_cat({format_value(a,left,True)},{format_value(b,right,True)})'
        integers = {'tlong', 'tbyte', 'tint', 'tbool'}
        if left.get('tag') in integers and right.get('tag') in integers:
            x = f'yv_truth({a})' if left['tag'] == 'tbool' else f'yv_l({a})'
            y = f'yv_truth({b})' if right['tag'] == 'tbool' else f'yv_l({b})'
            if 64 in (int_width(left), int_width(right)):
                x, y = f'(uint64_t){x}', f'(uint64_t){y}'
                if op in {'/', '%'}:
                    return f'cg_u64_divmod({x},{y},{int(op == "%")})'
            if op in {'==', '!=', '<', '>', '<=', '>='}: return f'yv_bool({x}{op}{y})'
            if op in {'+', '-', '*', '&', '|', '^'}:
                return f'yv_long((ylong)((uint64_t){x}{op}(uint64_t){y}))'
        code = {'==':'EQ','!=':'NE','in':'IN','+':'ADD','-':'SUB','*':'MUL','/':'DIV',
                '%':'MOD','<':'LT','>':'GT','<=':'LE','>=':'GE','&':'AND','|':'OR',
                '^':'XOR','<<':'SHL','>>':'SHR','>>>':'USHR'}[op]
        return f'cg_bin(CG_{code},{a},{b})'

    def array(self, node, expected=None):
        typ=expected if expected and expected.get('tag') in {'tarr','tarrfix'} else self.type_of(node)
        packed=typ.get('element')=='tbyte'
        if kind(node)=='arrrep':
            fn='cg_bytes_repeat' if packed else 'ya_rep'
            return f'{fn}({self.expr(node["v"])},{node["n"]})'
        return self.seq([self.expr(e) for e in node['elems']],lambda x:
            f'cg_bytes({len(x)},(Yv*[]){{'+','.join(x)+'})' if packed else
            f'yav({len(x)}'+(' ,'+','.join(x) if x else '')+')')

    def temp(self):
        self.serial += 1
        return 'v' + str(self.serial)

    def seq(self, expressions, result):
        names = [self.temp() for _ in expressions]
        setup = ''.join(f'Yv *{n}={e};' for n,e in zip(names, expressions))
        return '({' + setup + result(names) + ';})'

    def captures(self, node, name, inside=False):
        if isinstance(node, list):
            return any(self.captures(child, name, inside) for child in node)
        if not isinstance(node, dict):
            return False
        inside = inside or node.get('tag') == 'func'
        if inside and (node.get('tag') == 'id' and node.get('v') == name
                       or node.get('tag') == 'assign' and node.get('name') == name):
            return True
        return any(self.captures(child, name, inside) for child in node.values())

    def fn(self, node, binding='lambda'):
        name = 'cg_fn_' + re.sub(r'[^a-zA-Z0-9_]', '_', binding) + '_' + str(len(self.functions))
        self.functions.append('')
        index = len(self.functions)-1
        params = ''.join((f'Yv *{self.variables[p]}=args[{i}];' if p in self.variables else
                          self.store(p, f'args[{i}]', True) + ';') for i,p in enumerate(node['params']))
        env = ('CgEnv *env __attribute__((cleanup(cg_env_drop)))=cg_scope(f->env);'
               if any(p in self.captured for p in node['params']) else 'CgEnv *env=f->env;')
        native = {'y_host_machine': 'yv_long(cg_host_machine())',
                  'y_host_os': 'yv_long(cg_host_os())',
                  'y_os_exe_path': 'cg_exe_path(args[0],args[1])',
                  'y_bytes_zero': 'ya_bytes_zero(yv_l(args[0]))',
                  'y_copy_fwd': 'cg_copy_fwd(args[0],args[1],args[2])',
                  'y_num_min': 'cg_num_min(args[0],args[1])',
                  'y_num_max': 'cg_num_max(args[0],args[1])',
                  'y_num_abs': 'cg_num_abs(args[0])',
                  'y_num_clamp': 'cg_num_clamp(args[0],args[1],args[2])',
                  'y_num_umin': 'cg_num_umin(args[0],args[1])',
                  'y_num_umax': 'cg_num_umax(args[0],args[1])',
                  'y_num_uclamp': 'cg_num_uclamp(args[0],args[1],args[2])',
                  'y_num_fmin': 'cg_num_fmin(args[0],args[1])',
                  'y_num_fmax': 'cg_num_fmax(args[0],args[1])',
                  'y_num_fabs': 'cg_num_fabs(args[0])',
                  'y_num_fclamp': 'cg_num_fclamp(args[0],args[1],args[2])'}
        label = node.get('label')
        if label:
            if label not in native:
                raise ValueError('unsupported native label: ' + label)
            body = native[label]
        else:
            body = self.expr(node['body'])
        self.functions[index] = (f'static Yv *{name}(Yv *closure,size_t argc,Yv **args) {{'
            f'if(argc!={len(node["params"])}){{fputs("bootstrap: argument count\\n",stderr);exit(1);}}'
            'CgClosure *f=(CgClosure *)(intptr_t)yv_l(closure);' + env + params
            + self.local_declarations(node['body']) + f'return {body};}}')
        return f'cg_func({name},env,{len(node["params"])})'

    def place(self, node, value):
        k = kind(node)
        if k == 'id':
            return self.store(node['v'], value)
        if k == 'dot':
            return self.seq([self.expr(node['obj']),value],lambda x:f'yr_set({x[0]},{quote(node["key"])},{x[1]});{x[1]}')
        if k == 'index':
            return self.seq([self.expr(node['arr']),self.expr(node['idx']),value],lambda x:f'cg_index_set({x[0]},{x[1]},{x[2]});{x[2]}')
        raise ValueError('unsupported assignment place: '+k)

    def type_of(self,n):
        k=kind(n)
        if k=='cast': return n['typ']
        if k=='convert': return {'tag':'topt','of':n['typ']}
        inferred=n.get('inferred',{})
        if inferred.get('tag') not in {None,'tunk','tnone'}: return inferred
        if k=='id': return self.types.get(n['v'],{})
        if k=='block' and n['stmts']: return self.type_of(n['stmts'][-1])
        if k=='if' and n['has_else']: return self.type_of(n['then'])
        if k=='bstr': return {'tag':'tarr','element':'tbyte'}
        if k=='array':
            element=self.type_of(n['elems'][0]) if n['elems'] else {}
            return {'tag':'tarr','element':element.get('tag'),'of':element}
        if k=='slice': return self.type_of(n['arr'])
        if k=='index':
            arr=self.type_of(n['arr'])
            return arr.get('of') or {'tag':arr.get('element')}
        if k=='num':
            v=n['v'].replace('_','')
            if any(c in v for c in '.eE') and not v.startswith(('0x','0X')): return {'tag':'tfloat'}
        return {'tag':{'num':'tlong','str':'tstr','rec':'trec','func':'tfunc'}.get(k)}

    def type_test(self, value, typ):
        tag = typ['tag']
        if tag == 'tunion':
            return '(' + ' || '.join(self.type_test(value, m) for m in typ['members']) + ')'
        if tag in {'trec', 'tpat'}:
            # The compiler repeatedly asserts the same Node and Type shapes.
            # Share their tests rather than expanding every field at every site.
            tags = typ.get('field_tags')
            fields = tuple((field, BOX_TAG.get(tags[i]) if tags else None)
                           for i, field in enumerate(typ['fields']))
            name = self.shapes.setdefault((tag, fields), f'cg_shape_{len(self.shapes)}')
            return f'{name}({value})'
        if tag not in BOX_TAG: raise ValueError('unsupported type test ' + tag)
        return f'yv_tag({value})=={BOX_TAG[tag]}'

    def conversion(self, n):
        target = n['typ']
        source = self.type_of(n['e'])
        value = self.expr(n['e'])
        checked = int(kind(n) == 'convert')
        tag = target['tag']
        if tag == 'tstr' and not target.get('member'):
            return format_value(value, source)
        if source.get('tag') == 'tunion' or tag in {'trec', 'tunion'}:
            return self.seq([value], lambda x:
                f'cg_member({x[0]},{self.type_test(x[0],target)},{checked})')
        width = int_width(target)
        if width or tag == 'tfloat':
            if source.get('tag') == 'tfloat': value = f'cg_float_value({value})'
            if not checked and width and int_width(source):
                return f'cg_wrap({value},{width})'
            return f'cg_number({value},{width or 0},{int(int_width(source)==64)},{checked})'
        if source.get('tag') == tag: return value
        raise ValueError(f'unsupported conversion to {tag} at {n["line"]}:{n["col"]}')

    def update(self, target, op, rhs, prefix=True, rhs_type=None):
        k=kind(target)
        rhs_type=rhs_type or {}
        target_type=self.type_of(target)
        old=self.temp();value=self.temp();result=self.temp()
        if k=='id':
            setup='';read=self.read(target['v'])
            write=lambda v:self.store(target['v'], v)
        elif k=='dot':
            obj=self.temp();setup=f'Yv *{obj}={self.expr(target["obj"])};'
            read=f'cg_field({obj},{quote(target["key"])})'
            write=lambda v:f'yr_set({obj},{quote(target["key"])},{v})'
        elif k=='index':
            arr=self.temp();idx=self.temp()
            setup=f'Yv *{arr}={self.expr(target["arr"])};Yv *{idx}={self.expr(target["idx"])};'
            read=f'cg_index({arr},{idx})'
            write=lambda v:f'cg_index_set({arr},{idx},{v})'
        else: raise ValueError('unsupported compound place '+k)
        append='ya_push' if target_type.get('element') in {'tarr','tarrfix'} and target_type.get('element')==rhs_type.get('tag') and rhs_type.get('element') not in {'tarr','tarrfix',None} else 'cg_append'
        operation=(self.binary(op,old,value,target_type,rhs_type)
                   if target_type.get('tag') in {'tlong','tbyte','tint','tstr','tbool'} or op!='+'
                   else f'{append}({old},{value})')
        if target_type.get('tag') in {'tbyte','tint'}:
            operation=f'cg_wrap({operation},{int_width(target_type)})'
        return '({'+setup+f'Yv *{old}={read};Yv *{value}={rhs};Yv *{result}={operation};'+write(result)+';'+(result if prefix else old)+';})'

    def block(self, nodes, scope=True):
        out = '({'
        if scope and any(kind(n) == 'decl' and n['name'] in self.captured for n in nodes):
            out = '({' + self.scope()
        functions = [n for n in nodes if kind(n)=='decl' and kind(n['v'])=='func']
        for n in functions:
            out += self.store(n['name'], self.fn(n['v'], n['name']), True) + ';'
        out += 'Yv *result=yv_none();'
        for n in nodes:
            if n in functions:
                continue
            out += f'result={self.expr(n)};'
        return out+'result;})'

    def iteration_value(self, iterable, value):
        typ = self.type_of(iterable)
        if typ.get('tag') != 'tmap':
            return f'cg_index({value},yv_long(i))'
        # Maps use record storage. Iterate its insertion-ordered keys and
        # undo cg_map_key's conversion to text for non-string keys.
        key = f'{value}->u.r.keys[i]'
        tag = typ['key']
        if tag == 'tstr': return f'ys_cstr({key})'
        if tag == 'tbool': return f'yv_bool(strcmp({key},"true")==0)'
        if tag == 'tfloat': return f'yv_float(strtod({key},NULL))'
        if tag in {'tlong', 'tbyte', 'tint'}: return f'yv_long(strtoll({key},NULL,10))'
        raise ValueError('unsupported map key type: ' + tag)

    def expr(self,n):
        k = kind(n)
        if k in {'str','bstr','char'}:
            if k=='char': return f'cg_literal_long({int(n["v"])})'
            if k=='bstr': return f'bytes_of(ys({quote(n["v"])}))'
            return f'ys({quote(n["v"])})'
        if k=='num':
            v=n['v'].replace('_','')
            if any(c in v for c in '.eE') and not v.startswith(('0x','0X')):
                return f'yv_float({v})'
            return f'cg_literal_long((ylong)UINT64_C({int(v,0) if v.startswith(("0x","0o","0b")) else int(v)}))'
        if k=='bool': return 'yv_bool('+('1' if n['v']=='true' else '0')+')'
        if k=='void': return 'yv_none()'
        if k=='id':
            consts = {'none':'yv_none()','fs.START':'cg_literal_long(0)','fs.CURRENT':'cg_literal_long(1)','fs.END':'cg_literal_long(2)'}
            return consts[n['v']] if n['v'] in consts else self.read(n['v'])
        if k=='block': return self.block(n['stmts'])
        if k=='func': return self.fn(n)
        if k=='decl':
            value=self.array(n['v'],n['typ']) if kind(n['v']) in {'array','arrrep'} else self.expr(n['v'])
            return '({' + self.store(n['name'], value, True) + ';yv_none();})'
        if k=='typedef': return 'yv_none()'
        if k=='narrow': return self.expr(n['e'])
        if k in {'cast','convert'}: return self.conversion(n)
        if k=='matchend': return self.expr(n['e'])
        if k=='rectest':
            return self.seq([self.expr(n['e'])],lambda x:f'yv_bool({self.type_test(x[0],n["typ"])})')
        if k=='deref':
            width = int_width(self.type_of(n))
            if not width:
                raise ValueError('unsupported pointer load at ' + str(n['line']))
            return f'cg_load_integer({self.expr(n["e"])},{width})'
        if k=='addr':
            child=n['e']
            if kind(child)!='index': raise ValueError('address of non-array place is not implemented')
            array=child['arr']
            typ=self.type_of(array)
            stride=1 if typ.get('element')=='tbyte' else 8
            return self.seq([self.expr(array),self.expr(child['idx'])],lambda x:f'cg_address({x[0]},{x[1]},{stride})')
        if k=='assign': return self.store(n['name'], self.expr(n['v']))
        if k=='ret': return f'({{return {self.expr(n["e"])};yv_none();}})'
        if k in {'break','continue'}: return '({'+k+';yv_none();})'
        if k=='un': return f'cg_un({quote(n["op"])},{self.expr(n["e"])})'
        if k=='bin':
            op=n['op']
            if op in {'&&','||'}:
                return f'yv_bool(yv_truth({self.expr(n["l"])}) {op} yv_truth({self.expr(n["r"])}))'
            return self.seq([self.expr(n['l']),self.expr(n['r'])],lambda x:self.binary(op,x[0],x[1],self.type_of(n['l']),self.type_of(n['r'])))
        if k=='if': return f'(yv_truth({self.expr(n["cond"])})?{self.expr(n["then"])}:{self.expr(n["els"]) if n["has_else"] else "yv_none()"})'
        if k=='while': return f'({{while(yv_truth({self.expr(n["cond"])})){{{self.expr(n["body"])};}}yv_none();}})'
        if k=='for': return f'({{{self.expr(n["init"])};for(;yv_truth({self.expr(n["cond"])});{self.expr(n["step"])}){{{self.expr(n["body"])};}}yv_none();}})'
        if k=='forrange':
            name = n['name']
            sync = '' if self.captures(n['body'], name) else (
                f'CgRange range __attribute__((cleanup(cg_range_sync)))={{env,{quote(name)},&i}};'
                if name in self.captured else
                f'CgLocalRange range __attribute__((cleanup(cg_local_range_sync)))={{&{self.variables[name]},&i}};')
            scope = self.scope() if name in self.captured else ''
            bind = self.store(name, 'yv_long(i)', True)
            return self.seq([self.expr(n['lo']),self.expr(n['hi'])],lambda x:f'for(ylong i=yv_l({x[0]}),end=yv_l({x[1]});i<end;++i){{{scope}{bind};{sync}{self.expr(n["body"])};}}yv_none()')
        if k=='foreach':
            scope = self.scope() if n['name'] in self.captured else ''
            def loop(values):
                source = values[0]
                bind = self.store(n['name'], self.iteration_value(n['iter'], source), True)
                return f'for(ylong i=0;i<yv_len({source});++i){{{scope}{bind};{self.expr(n["body"])};}}yv_none()'
            return self.seq([self.expr(n['iter'])], loop)
        if k in {'array','arrrep'}: return self.array(n)
        if k in {'rec','map'}:
            if '...' in n['keys']:
                record = self.temp()
                def spread(values):
                    fields = ''.join(f'cg_spread({record},{value});' if key == '...'
                                     else f'yr_set({record},{quote(key)},{value});'
                                     for key, value in zip(n['keys'], values))
                    return f'Yv *{record}=yr(0);' + fields + record
                return self.seq([self.expr(v) for v in n['vals']], spread)
            if k=='rec' and len(set(n['keys']))==len(n['keys']):
                keys=','.join(quote(key) for key in n['keys'])
                return self.seq([self.expr(v) for v in n['vals']],lambda x:
                    f'static char *const cg_keys[]={{'+keys+'};'+
                    f'cg_record({len(x)},cg_keys,(Yv*[]){{'+','.join(x)+'})')
            return self.seq([self.expr(v) for v in n['vals']],lambda x:f'yr({len(x)}'+''.join(','+quote(key)+','+val for key,val in zip(n['keys'],x))+')')
        if k=='dot':
            obj=self.expr(n['obj'])
            if n['key']=='ptr' and self.type_of(n['obj']).get('tag') in {'tarr','tarrfix'}:
                stride = 1 if self.type_of(n['obj']).get('element') == 'tbyte' else 8
                return f'cg_address({obj},cg_literal_long(0),{stride})'
            return f'yv_long(yv_len({obj}))' if n['key']=='length' else f'cg_field({obj},{quote(n["key"])})'
        if k=='index': return self.seq([self.expr(n['arr']),self.expr(n['idx'])],lambda x:f'cg_index({x[0]},{x[1]})')
        if k=='slice': return self.seq([self.expr(n[f]) for f in ('arr','lo','hi')],lambda x:'cg_slice('+','.join(x)+')')
        if k=='idxassign': return self.place(dict(tag='index',arr=n['arr'],idx=n['idx']),self.expr(n['v']))
        if k=='dotassign': return self.place(dict(tag='dot',obj=n['obj'],key=n['key']),self.expr(n['v']))
        if k=='opassign':
            value=self.expr(n['v'])
            return self.update(n['tgt'],n['op'],value,rhs_type=self.type_of(n['v']))
        if k=='incdec':
            return self.update(n['tgt'],'+' if n['op']=='++' else '-', 'yv_long(1)',n['pre'])
        if k=='call': return self.call(n)
        raise ValueError(f'unsupported AST form {k} at {n.get("line")}:{n.get("col")}')

    def call(self,n):
        args=[self.expr(a) for a in n['args']]
        name=n['callee'].get('v','') if kind(n['callee'])=='id' else ''
        if '#method#' in name:
            prefix, rest = name.split('#method#', 1)
            if prefix in {'fs.', 'io.', 'env.', 'process.'}:
                name = prefix + rest.split('#', 1)[0]
        if kind(n['callee'])=='dot':
            dot=n['callee'];key=dot['key'];obj=dot['obj']
            if kind(obj)=='id' and obj['v'] in {'fs','io','env','process'}:
                name=obj['v']+'.'+key
            else:
                methods={'contains':'yv_bool(yv_tag({0})==Y_STR?ys_index_of({0},{1})>=0:yv_l(cg_find({0},{1}))>=0)','index':'cg_find({0},{1})','pop':'cg_pop({0})','remove':'cg_remove({0},{1})','some':'cg_iter({0},{1},1)','all':'cg_iter({0},{1},2)','map':'cg_iter({0},{1},3)','filter':'cg_iter({0},{1},4)','find':'cg_iter({0},{1},5)','sort':'cg_sort({0},{1},0)','sorted':'cg_sort({0},{1},1)','reduce':'cg_reduce({0},{1},{2})','foreach':'cg_iter({0},{1},0)','split':'ys_split({0},{1})',
                         'join':'ys_join({0},{1})','trim':'ys_trim({0})','strip':'ys_trim({0})',
                         'trim_start':'cg_trim_start({0})','lstrip':'cg_trim_start({0})',
                         'trim_end':'cg_trim_end({0})','rstrip':'cg_trim_end({0})',
                         'lower':'cg_str_case({0},65,90,32)','upper':'cg_str_case({0},97,122,-32)',
                         'repeat':'cg_str_repeat({0},{1})',
                         'count':'cg_matches({0},{1},NULL)',
                         'replace':'cg_matches({0},{1},{2})',
                         'starts_with':'yv_bool(ys_starts_with({0},{1}))',
                         'ends_with':'yv_bool(ys_ends_with({0},{1}))',
                         'index_of':'yv_long(ys_index_of({0},{1}))',
                         'last_index_of':'yv_long(ys_last_index_of({0},{1}))'}
                if key in methods: return self.seq([self.expr(obj)]+args,lambda x:methods[key].format(*x))
        follow = 'yv_truth({1})' if len(args)>1 else '1'
        direct={'io.succeeded':'yv_bool(yr_has({0},"value"))',
                'io.text_option':'cg_field({0},"value")',
                'io.buffer':'ya_bytes_zero(yv_l({0}))',
                'io.bytes_option':'cg_field({0},"value")',
                'io.count_option':'cg_field({0},"value")',
                'io.strings_option':'cg_field({0},"value")',
                'env.get':'fs_getenv({0})','env.entries':'cg_environ()','env.cwd':'cg_cwd()',
                'fs.read_text':'cg_io_result("read",read_file({0}))',
                'fs.write_text':'cg_written(write_file({0},{1}),{1})',
                'fs.make_dir':'cg_void_result(cg_io_status("make_dir",yv_truth(fs_make_dir({0},yv_l({1})))))',
                'fs.make_dirs':'cg_void_result(cg_io_status("make_dir",yv_truth(fs_make_dirs({0}))))',
                'fs.is_dir':'('+follow+'?fs_is_dir({0}):yv_bool((fs_path_mode_itself({0}) & 61440) == 16384))',
                'fs.exists':'yv_bool('+follow+'?access({0}->u.s.p,F_OK)==0:fs_path_mode_itself({0})>=0)',
                'fs.mode':'cg_mode({0},'+follow+')',
                'fs.is_file':'fs_is_file({0})',
                'fs.remove_dir':'cg_void_result(cg_io_status("remove_dir",yv_truth(fs_remove_dir({0}))))',
                'fs.remove_file':'cg_void_result(cg_io_status("remove_file",remove_file({0})))',
                'fs.open':'cg_open({0},{1})' if len(args)>1 else 'cg_open({0},ys("r"))',
                'fs.create_new':'cg_open({0},ys("x"))',
                'fs.file_option':'cg_field({0},"value")',
                'fs.from_fd':'yr(1,"fd",{0})',
                'fs.rename':'cg_void_result(cg_io_status("rename",yv_truth(fs_rename({0},{1}))))',
                'fs.read_into':'yv_long(fs_read_into(yv_l(cg_field({0},"fd")),{1},yv_l({2}),yv_l({3})))',
                'fs.seek':'cg_seek({0},{1},{2})',
                'fs.close':'cg_void_result(cg_close({0}))',
                'fs.read':'cg_io_result("read",fs_read_bytes({0}))',
                'fs.list_dir':'cg_io_result("list_dir",fs_list_dir({0}))',
                'fs.read_all':'cg_io_result("read",read_all_bytes(yv_l(cg_field({0},"fd"))))',
                'fs.write_all':'cg_written(write_data(yv_l(cg_field({0},"fd")),{1}),{1})',
                'fs.write':'cg_written(write_bytes({0},{1},yv_l({2})),{1})',
                'wait_pid':'yv_long(wait_pid(yv_l({0})))',
                'len':'yv_long(yv_len({0}))','ord':'yv_long(ys_ord({0}))',
                'argv':'argv_()',
                'exit':'(exit_(yv_l({0})),yv_none())','unwrap':'yv_unwrap({0})','some':'{0}',
                'process.shell':'{0}','process.run':'cg_run_shell({0})',
                'process.succeeded':'yv_bool(yr_has({0},"value") && yv_l(cg_field(cg_field({0},"value"),"code"))==0)',
                'is_some':'yv_bool(!yv_is_none({0}))','clock_us':'yv_long(clock_us())',
                'heap_used':'yv_long(heap_used())','bytes':'bytes_of({0})','from_bytes':'from_bytes({0})',
                'trim':'ys_trim({0})','split':'ys_split({0},{1})','join':'ys_join({0},{1})',
                'index_of':'yv_long(ys_index_of({0},{1}))','chr':'ys_chr(yv_l({0}))',
                'push':'ya_push({0},{1})',
                'byte_at':'yv_long(ys_byte_at({0},yv_l({1})))',
                'byte_len':'yv_long(byte_len({0}))',
                'last_index_of':'yv_long(ys_last_index_of({0},{1}))',
                'is_none':'yv_bool(yv_is_none({0}))',
                'opt$test':'yv_bool(!yv_is_none({0}))','opt$val':'yv_unwrap({0})',
                'region$':'{0}','region$auto':'{0}','heap$':'{0}'}
        if name in {'ptr_addr','ptr_from'}: return self.seq(args,lambda x:x[0])
        if name=='syscall': return self.seq(args,lambda x:f'cg_syscall({len(x)},(Yv*[]){{'+','.join(x)+'})')
        if name in ('print','println','eprint','eprintln'):
            stream = 'stderr' if name.startswith('e') else 'stdout'
            write = 'eputs_' if stream == 'stderr' else 'puts_'
            newline = f'fputc(10,{stream});' if name.endswith('ln') else ''
            return self.seq(args,lambda x:''.join(f'{write}({format_value(v,self.type_of(a))});'
                for v,a in zip(x,n['args']))+newline+f'fflush({stream});yv_none()')
        if name in direct: return self.seq(args,lambda x:direct[name].format(*x))
        return self.seq([self.expr(n['callee'])]+args,lambda x:f'cg_call({x[0]},{len(args)},(Yv*[]){{'+','.join(x[1:])+'})')

    def generate(self,tree):
        self.bindings(tree)
        def collect(node):
            if isinstance(node,dict):
                if node.get('tag')=='decl': self.types[node['name']]=node['typ']
                if node.get('tag')=='func': self.types.update(zip(node['params'],node['ptypes']))
                for child in node.values(): collect(child)
            elif isinstance(node,list):
                for child in node: collect(child)
        collect(tree)
        body=self.block(tree['stmts'],False)
        declarations='\n'.join(re.match(r'.*?\)',fn).group(0)+';' for fn in self.functions)
        globals_ = ''.join(f'static Yv *{self.variables[name]};' for name in sorted(self.globals))
        shapes = []
        for (tag, fields), name in self.shapes.items():
            tests = ['yv_tag(v)==Y_REC']
            if tag == 'trec': tests.append(f'v->u.r.len=={len(fields)}')
            tests.extend(f'yv_tag(cg_field(v,{quote(key)}))=={box}' if box and box != 'Y_NONE'
                         else f'yr_has(v,{quote(key)})' for key, box in fields)
            shapes.append(f'static int {name}(Yv *v){{return ' + ' && '.join(tests) + ';}')
        return ('/* Generated from Y; do not edit. */\n#include "runtime.h"\n'+globals_+'\n'+
                '\n'.join(shapes)+'\n'+declarations+'\n'+'\n'.join(self.functions)+
                '\nint main(int argc,char **argv){yv_set_argv(argc,argv);CgEnv *env __attribute__((cleanup(cg_env_drop)))=cg_scope(NULL);'+self.local_declarations(tree)+body+';return 0;}\n')
