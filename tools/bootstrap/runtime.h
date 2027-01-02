/* Runtime support for generated GNU99 C. Compiler logic is generated from Y. */
#include "yv.h"
#include "host.h"
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <ctype.h>
#include <errno.h>
#include <inttypes.h>

static ylong cg_host_machine(void) {
#ifdef __aarch64__
    return 183;
#else
    return 62;
#endif
}

static ylong cg_host_os(void) {
#ifdef _WIN32
    return 1;
#else
    return 0;
#endif
}

static inline Yv *cg_long(ylong n) {
    return yv_fits_immediate(n) ? yv_immediate(n) : yv_long(n);
}
#define yv_long cg_long
#define cg_literal_long(n) (__extension__({static Yv cg_literal={.tag=Y_LONG,.u={.l=(n)}};yv_fits_immediate(n)?yv_immediate(n):&cg_literal;}))

// Keep primitive access in generated C visible to GCC without LTO.
static inline ylong cg_unbox_long(const Yv *v) { return yv_long_value(v); }
#define yv_l cg_unbox_long

/* Both methods scan non-overlapping matches. A null replacement selects count. */
static int cg_str_ws(unsigned char c) { return c == 32 || c == 9 || c == 10 || c == 13; }
static Yv *cg_trim_start(Yv *s) {
    size_t i = 0, n = s->u.s.n;
    while (i < n && cg_str_ws((unsigned char)s->u.s.p[i])) ++i;
    return i == 0 ? s : ys_n(s->u.s.p + i, n - i);
}
static Yv *cg_trim_end(Yv *s) {
    size_t n = s->u.s.n;
    while (n > 0 && cg_str_ws((unsigned char)s->u.s.p[n - 1])) --n;
    return n == s->u.s.n ? s : ys_n(s->u.s.p, n);
}
static Yv *cg_str_case(Yv *s, unsigned char lo, unsigned char hi, int delta) {
    size_t n = s->u.s.n;
    Yv *out = ys_n(s->u.s.p, n);
    for (size_t i = 0; i < n; ++i) {
        unsigned char c = (unsigned char)out->u.s.p[i];
        if (c >= lo && c <= hi) out->u.s.p[i] = (char)(c + delta);
    }
    return out;
}
static Yv *cg_str_repeat(Yv *s, Yv *count) {
    ylong n = yv_l(count);
    size_t m = s->u.s.n;
    if (n <= 0 || m == 0) return ys("");
    if ((uint64_t)n > (SIZE_MAX - 1) / m) exit(1);
    size_t total = (size_t)n * m;
    char *buf = malloc(total + 1);
    if (!buf) exit(1);
    for (ylong i = 0; i < n; ++i) memcpy(buf + (size_t)i * m, s->u.s.p, m);
    Yv *out = ys_n(buf, total);
    free(buf);
    return out;
}
static Yv *cg_matches(Yv *s, Yv *pat, Yv *replacement) {
    size_t n = s->u.s.n, m = pat->u.s.n, start = 0, count = 0;
    if (!m || m > n) return replacement ? s : yv_long(0);
    Yv *parts = replacement ? yav(0) : NULL;
    for (size_t i = 0; i <= n - m;) {
        if (memcmp(s->u.s.p + i, pat->u.s.p, m) != 0) {
            ++i;
            continue;
        }
        if (parts) ya_push(parts, ys_n(s->u.s.p + start, i - start));
        ++count;
        i += m;
        start = i;
    }
    if (!parts) return yv_long((ylong)count);
    if (!count) return s;
    ya_push(parts, ys_n(s->u.s.p + start, n - start));
    return ys_join(parts, replacement);
}

/* Options in this backend are the payload itself or Y_NONE. */
static Yv *cg_member(Yv *v, int matches, int checked) {
    if (matches) return v;
    if (checked) return yv_none();
    fputs("runtime error: a union value cast to a member it does not hold\n", stderr);
    exit(1);
}

/* A lossless implicit integer-to-float widening may still be a boxed word. */
static inline Yv *cg_float_value(Yv *v) {
    return yv_tag(v) == Y_LONG ? yv_float((double)yv_l(v)) : v;
}

static Yv *cg_bytes_str(Yv *v) {
    if (yv_is_none(v)) return ys("none");
    static const char hex[] = "0123456789abcdef";
    size_t n = v->u.a.len;
    if (n > (SIZE_MAX - sizeof(Yv) - 4) / 4) exit(1);
    Yv *s = malloc(sizeof(*s) + 4*n + 4);
    if (!s) exit(1);
    s->tag = Y_STR;
    char *p = s->u.s.p = (char *)(s + 1);
    *p++ = 'b'; *p++ = '\'';
    for (size_t i = 0; i < n; ++i) {
        unsigned char c = (unsigned char)yv_l(ya_get(v, (ylong)i));
        if (c == '\'' || c == '\\') { *p++ = '\\'; *p++ = c; }
        else if (c == '\n' || c == '\t' || c == '\r') {
            *p++ = '\\'; *p++ = c == '\n' ? 'n' : c == '\t' ? 't' : 'r';
        } else if (c >= 32 && c < 127) *p++ = c;
        else { *p++ = '\\'; *p++ = 'x'; *p++ = hex[c >> 4]; *p++ = hex[c & 15]; }
    }
    *p++ = '\''; *p = 0;
    s->u.s.n = (size_t)(p - s->u.s.p);
    return s;
}

static Yv *cg_u64_str(Yv *v) {
    if (yv_is_none(v)) return ys("none");
    char buf[21];
    int n = snprintf(buf, sizeof(buf), "%" PRIu64, (uint64_t)yv_l(v));
    return ys_n(buf, (size_t)n);
}

static Yv *cg_u64_divmod(uint64_t x, uint64_t y, int remainder) {
    if (!y) exit(1);
    return yv_long((ylong)(remainder ? x % y : x / y));
}

static Yv *cg_num_min(Yv *a, Yv *b) { return yv_l(a) < yv_l(b) ? a : b; }
static Yv *cg_num_max(Yv *a, Yv *b) { return yv_l(a) > yv_l(b) ? a : b; }
static Yv *cg_num_abs(Yv *x) { ylong v = yv_l(x); return v < 0 ? yv_long((ylong)(0 - (uint64_t)v)) : x; }
static Yv *cg_num_clamp(Yv *x, Yv *lo, Yv *hi) {
    ylong v = yv_l(x), l = yv_l(lo), h = yv_l(hi);
    return v < l ? lo : v > h ? hi : x;
}
static Yv *cg_num_umin(Yv *a, Yv *b) { return (uint64_t)yv_l(a) < (uint64_t)yv_l(b) ? a : b; }
static Yv *cg_num_umax(Yv *a, Yv *b) { return (uint64_t)yv_l(a) > (uint64_t)yv_l(b) ? a : b; }
static Yv *cg_num_uclamp(Yv *x, Yv *lo, Yv *hi) {
    uint64_t v = (uint64_t)yv_l(x), l = (uint64_t)yv_l(lo), h = (uint64_t)yv_l(hi);
    return v < l ? lo : v > h ? hi : x;
}
static Yv *cg_num_fmin(Yv *a, Yv *b) {
    double x = yv_f(a), y = yv_f(b);
    if (x != x) return b;
    if (y != y) return a;
    if (x < y) return a;
    if (y < x) return b;
    return signbit(x) ? a : b;
}
static Yv *cg_num_fmax(Yv *a, Yv *b) {
    double x = yv_f(a), y = yv_f(b);
    if (x != x) return b;
    if (y != y) return a;
    if (x > y) return a;
    if (y > x) return b;
    return signbit(x) ? b : a;
}
static Yv *cg_num_fabs(Yv *x) { double v = yv_f(x); return v <= 0.0 ? yv_float(0.0 - v) : x; }
static Yv *cg_num_fclamp(Yv *x, Yv *lo, Yv *hi) {
    double v = yv_f(x), l = yv_f(lo), h = yv_f(hi);
    return v < l ? lo : v > h ? hi : x;
}

/* Widths are signed as in rt.y: -16 is i16, 16 is u16, 0 is float.
 * Keep u64 in the same word as long, interpreting the sign at typed sites. */
static inline ylong cg_low_bits(ylong x, int width) {
    int shift = 64 - abs(width);
    uint64_t bits = (uint64_t)x << shift;
    return width < 0 ? (ylong)bits >> shift : (ylong)(bits >> shift);
}

static inline Yv *cg_wrap(Yv *v, int width) {
    ylong x = yv_l(v), result = cg_low_bits(x, width);
    return result == x ? v : yv_long(result);
}

static Yv *cg_parse_u64(Yv *s) {
    const char *start = s->u.s.p, *end = start + s->u.s.n;
    while (start < end && isspace((unsigned char)*start)) ++start;
    char *p;
    errno = 0;
    uint64_t x = strtoull(start, &p, 10);
    if (p == start || errno == ERANGE || (*start == '-' && x)) return yv_none();
    while (p < end && isspace((unsigned char)*p)) ++p;
    return p == end ? yv_long((ylong)x) : yv_none();
}

/* Match y_str_tofloat's decimal scan, not strtod's exponent, hex, NaN
 * and infinity grammar. End at the byte length, not an embedded NUL. */
static Yv *cg_parse_float(Yv *s) {
    const char *p = s->u.s.p, *end = p + s->u.s.n;
    while (p < end && isspace((unsigned char)*p)) ++p;
    int negative = p < end && *p == '-';
    if (negative || (p < end && *p == '+')) ++p;
    int dot = 0, digits = 0;
    double value = 0, scale = 0.1;
    while (p < end) {
        if (*p == '.' && !dot) {
            dot = 1;
        } else if (*p >= '0' && *p <= '9') {
            digits = 1;
            if (dot) {
                value += (*p - '0') * scale;
                scale *= 0.1;
            } else {
                value = value * 10.0 + (*p - '0');
            }
        } else break;
        ++p;
    }
    while (p < end && isspace((unsigned char)*p)) ++p;
    if (!digits || p != end || !isfinite(value)) return yv_none();
    return yv_float(negative ? -value : value);
}

static Yv *cg_number(Yv *v, int width, int from_u64, int checked) {
    if (yv_tag(v) == Y_STR) {
        if (!width) return cg_parse_float(v);
        if (width == 64) return cg_parse_u64(v);
        v = ys_tolong_opt(v);
        if (yv_is_none(v) || width == -64) return v;
    }
    if (yv_tag(v) == Y_FLOAT) {
        if (!width) return v;
        double f = yv_f(v), n = trunc(f);
        double limit = ldexp(1.0, abs(width) - (width < 0));
        /* Test the half-open interval before any C float-to-int cast.
         * In particular, (double)INT64_MAX itself is already out of range. */
        if (!(n >= (width < 0 ? -limit : 0.0) && n < limit)) {
            if (checked) return yv_none();
            fputs(width == -64 ? "runtime error: a float with no integer part a long holds\n"
                              : "runtime error: float out of integer range\n", stdout);
            exit(1);
        }
        if (checked && n != f) return yv_none();
        return yv_long(width == 64 ? (ylong)(uint64_t)n : (ylong)n);
    }
    ylong x = yv_l(v);
    if (!width) {
        double f = from_u64 ? (double)(uint64_t)x : (double)x;
        if (checked && (from_u64 ? f >= 0x1p64 || (uint64_t)f != (uint64_t)x
                                 : f >= 0x1p63 || (ylong)f != x)) return yv_none();
        return yv_float(f);
    }
    if (!checked) return cg_wrap(v, width);
    if (x < 0 && from_u64 != (width == 64)) return yv_none();
    return x == cg_low_bits(x, width) ? v : yv_none();
}

// Each typed field site usually sees one record shape. Validate the hint so
// unions, maps, spreads and records grown after construction remain correct.
static Yv *cg_field_get(const Yv *v,const char *key,size_t *hint) {
    if(!v || yv_tag(v)!=Y_REC)return yv_none();
    size_t at=*hint;
    if(at<v->u.r.len && (v->u.r.keys[at]==key || !strcmp(v->u.r.keys[at],key)))return v->u.r.vals[at];
    for(at=0;at<v->u.r.len;++at) {
        if(v->u.r.keys[at]==key || !strcmp(v->u.r.keys[at],key)) {
            *hint=at;return v->u.r.vals[at];
        }
    }
    return yv_none();
}
#define cg_field(v,key) (__extension__({static size_t cg_hint;cg_field_get((v),(key),&cg_hint);}))

static Yv *cg_record(size_t n,char *const *keys,Yv **values) {
    Yv *v=malloc(sizeof(*v)+n*sizeof(Yv *));
    if(!v)exit(1);
    v->tag=Y_REC;v->u.r.keys=(char **)keys;v->u.r.vals=(Yv **)(v+1);
    v->u.r.len=v->u.r.cap=n;
    if(n)memcpy(v->u.r.vals,values,n*sizeof(Yv *));
    return v;
}

typedef Yv *(*CgCode)(Yv *, size_t, Yv **);
typedef struct { CgCode code; struct CgEnv *env; size_t arity; } CgClosure;
typedef struct { const char *name; Yv *value; } CgBinding;
typedef struct CgEnv { struct CgEnv *parent; size_t len, cap, refs; CgBinding *bindings; } CgEnv;
static size_t cg_hash(const char *name) {
    size_t h=1469598103934665603ULL;
    for(const unsigned char *p=(const unsigned char *)name;*p;++p)h=(h^*p)*1099511628211ULL;
    return h;
}
static CgBinding *cg_binding(CgEnv *e,const char *name) {
    size_t at=cg_hash(name)&(e->cap-1);
    while(e->bindings[at].name && strcmp(e->bindings[at].name,name))at=(at+1)&(e->cap-1);
    return e->bindings+at;
}
static CgEnv *cg_scope(CgEnv *parent) {
    CgEnv *e=calloc(1,sizeof(*e));if(!e){fputs("bootstrap: out of memory\n",stderr);exit(1);}
    e->parent=parent;e->refs=1;if(parent)++parent->refs;
    e->cap=8;e->bindings=calloc(e->cap,sizeof(*e->bindings));if(!e->bindings)exit(1);
    return e;
}
static void cg_env_drop(CgEnv **slot) {
    CgEnv *e=*slot;
    while(e && --e->refs==0){CgEnv *parent=e->parent;free(e->bindings);free(e);e=parent;}
}
static Yv *cg_define(CgEnv *env,const char *name,Yv *v) {
    CgEnv *e=env;
    if((e->len+1)*2>=e->cap) {
        CgBinding *old=e->bindings;size_t cap=e->cap;e->cap*=2;
        e->bindings=calloc(e->cap,sizeof(*e->bindings));if(!e->bindings)exit(1);
        for(size_t i=0;i<cap;++i)if(old[i].name)*cg_binding(e,old[i].name)=old[i];
        free(old);
    }
    CgBinding *b=cg_binding(e,name);if(!b->name){b->name=name;++e->len;}b->value=v;return v;
}
static Yv *cg_get(CgEnv *env,const char *name) {
    for(CgEnv *e=env;e;e=e->parent) {
        CgBinding *b=cg_binding(e,name);if(b->name)return b->value;
    }
    fprintf(stderr,"bootstrap: undefined binding %s\n",name);exit(1);
}
static Yv *cg_set(CgEnv *env,const char *name,Yv *v) {
    for(CgEnv *e=env;e;e=e->parent) {
        CgBinding *b=cg_binding(e,name);if(b->name)return b->value=v;
    }
    fprintf(stderr,"bootstrap: assignment to undefined binding %s\n",name);exit(1);
}
typedef struct { Yv **value; ylong *index; } CgLocalRange;
static void cg_local_range_sync(CgLocalRange *range) {
    *range->index = yv_l(*range->value);
}
static Yv *cg_func(CgCode code, CgEnv *env, size_t arity) {
    CgClosure *f = malloc(sizeof(*f));
    if (!f) exit(1);
    f->code = code; f->env = env; f->arity=arity; ++env->refs;
    return yv_long((ylong)(intptr_t)f);
}
static Yv *cg_call(Yv *v, size_t n, Yv **args) {
    if(yv_tag(v)!=Y_LONG || yv_l(v)<4096){fputs("bootstrap: called non-function\n",stderr);exit(1);}
    CgClosure *f = (CgClosure *)(intptr_t)yv_l(v);
    return f->code(v, n, args);
}
/* The checker's integer-constant table uses renamed identifiers as keys.
 * Map literals already use the record storage; missing keys return none. */
static const char *cg_map_key(Yv *key) {
    if (yv_tag(key) != Y_STR) key = ys_tostring(key);
    if (memchr(key->u.s.p, 0, key->u.s.n)) {
        fputs("bootstrap: embedded NUL in map key\n", stderr);
        exit(1);
    }
    return key->u.s.p;
}
static Yv *cg_index(Yv *a, Yv *i) {
    if (yv_tag(a) == Y_REC) return yr_get(a, cg_map_key(i));
    return yv_tag(a) == Y_STR ? yv_long(ys_byte_at(a, yv_l(i))) : ya_get(a, yv_l(i));
}
static void cg_index_set(Yv *a, Yv *i, Yv *value) {
    if (yv_tag(a) == Y_REC) yr_set(a, cg_map_key(i), value);
    else ya_set(a, yv_l(i), value);
}
static Yv *cg_bytes(size_t n,Yv **values) {
    Yv *a=ya_bytes_zero((ylong)n);
    for(size_t i=0;i<n;++i)((unsigned char *)a->u.a.items)[i]=(unsigned char)yv_l(values[i]);
    return a;
}
static Yv *cg_bytes_repeat(Yv *value,ylong n) {
    Yv *a=ya_bytes_zero(n);
    if(n>0)memset(a->u.a.items,(unsigned char)yv_l(value),(size_t)n);
    return a;
}
static void cg_spread(Yv *record, Yv *source) {
    if (!source || yv_tag(source) != Y_REC) {
        fputs("bootstrap: spread of non-record\n", stderr);
        exit(1);
    }
    for (size_t i = 0; i < source->u.r.len; ++i)
        yr_set(record, source->u.r.keys[i], source->u.r.vals[i]);
}
static Yv *cg_slice(Yv *a, Yv *lo, Yv *hi) {
    ylong l = yv_is_none(lo) ? 0 : yv_l(lo), h = yv_is_none(hi) ? yv_len(a) : yv_l(hi);
    return yv_tag(a) == Y_STR ? ys_slice(a, l, h) : ya_slice(a, l, h);
}
static Yv *cg_append(Yv *a, Yv *b) {
    if (yv_tag(a) == Y_STR) return ys_cat(a,ys_tostring(b));
    if (yv_tag(a)==Y_FLOAT || yv_tag(b)==Y_FLOAT) return yv_float(yv_f(a)+yv_f(b));
    if (yv_tag(a) != Y_ARR) return yv_long((ylong)((uint64_t)yv_l(a)+(uint64_t)yv_l(b)));
    if (yv_tag(b) == Y_ARR) {
        size_t n = b->u.a.len;
        for (size_t i = 0; i < n; ++i) ya_push(a, ya_get(b,(ylong)i));
    } else ya_push(a, b);
    return a;
}
static int cg_equal(Yv *a, Yv *b) {
    if (yv_tag(a) == Y_NONE || yv_tag(b) == Y_NONE) return yv_tag(a) == yv_tag(b);
    if (yv_tag(a) == Y_FLOAT || yv_tag(b) == Y_FLOAT) return yv_f(a) == yv_f(b);
    if (a == b) return 1;
    if (yv_tag(a) != yv_tag(b)) return 0;
    if (yv_tag(a) == Y_REC) return 0; /* records and maps compare by identity */
    if (yv_tag(a) == Y_STR)
        return a->u.s.n == b->u.s.n && !memcmp(a->u.s.p, b->u.s.p, a->u.s.n);
    if (yv_tag(a) == Y_ARR) {
        if (a->u.a.len != b->u.a.len) return 0;
        for (size_t i = 0; i < a->u.a.len; ++i)
            if (!cg_equal(ya_get(a,(ylong)i), ya_get(b,(ylong)i))) return 0;
        return 1;
    }
    return yv_eq(a, b);
}
typedef enum { CG_EQ,CG_NE,CG_IN,CG_ADD,CG_SUB,CG_MUL,CG_DIV,CG_MOD,
    CG_LT,CG_GT,CG_LE,CG_GE,CG_AND,CG_OR,CG_XOR,CG_SHL,CG_SHR,CG_USHR } CgOp;
static Yv *cg_bin(CgOp op, Yv *a, Yv *b) {
    ylong x = yv_l(a), y = yv_l(b);
    uint64_t ux = (uint64_t)x, uy = (uint64_t)y;
    if (op==CG_EQ) return yv_bool(cg_equal(a,b));
    if (op==CG_NE) return yv_bool(!cg_equal(a,b));
    if (yv_tag(a)==Y_FLOAT || yv_tag(b)==Y_FLOAT) {
        double u=yv_f(a),v=yv_f(b);
        if(op==CG_ADD)return yv_float(u+v);
        if(op==CG_SUB)return yv_float(u-v);
        if(op==CG_MUL)return yv_float(u*v);
        if(op==CG_DIV)return yv_float(u/v);
        if(op==CG_LT)return yv_bool(u<v);
        if(op==CG_GT)return yv_bool(u>v);
        if(op==CG_LE)return yv_bool(u<=v);
        if(op==CG_GE)return yv_bool(u>=v);
    }
    if (op==CG_IN) {
        if (yv_tag(b) == Y_ARR) {
            for (size_t i=0; i<b->u.a.len; ++i) if (cg_equal(a,ya_get(b,(ylong)i))) return yv_bool(1);
            return yv_bool(0);
        }
        return yv_bool(ys_index_of(b,a)>=0);
    }
    if (op==CG_ADD && (yv_tag(a)==Y_STR || yv_tag(b)==Y_STR)) return ys_cat(ys_tostring(a),ys_tostring(b));
    if (yv_tag(a) == Y_STR && yv_tag(b) == Y_STR) {
        x = ys_cmp(a,b); y = 0;
    }
    if (op==CG_LT) return yv_bool(x<y);
    if (op==CG_GT) return yv_bool(x>y);
    if (op==CG_LE) return yv_bool(x<=y);
    if (op==CG_GE) return yv_bool(x>=y);
    if (op==CG_ADD) {
        if (yv_tag(a) == Y_ARR) return cg_append(ya_slice(a,0,yv_len(a)),b);
        return yv_long((ylong)(ux+uy));
    }
    if (op==CG_SUB) return yv_long((ylong)(ux-uy));
    if (op==CG_MUL) return yv_long((ylong)(ux*uy));
    if (op==CG_DIV) { if (!y) exit(1); return yv_long(x==INT64_MIN && y==-1 ? x : x/y); }
    if (op==CG_MOD) { if (!y) exit(1); return yv_long(x==INT64_MIN && y==-1 ? 0 : x%y); }
    if (op==CG_AND) return yv_long(x&y);
    if (op==CG_OR) return yv_long(x|y);
    if (op==CG_XOR) return yv_long(x^y);
    if (op==CG_SHL) { if(y<0)exit(1); return yv_long(y>=64 ? 0 : (ylong)(ux<<y)); }
    if (op==CG_SHR) { if(y<0)exit(1); return yv_long(y>=64 ? (x<0?-1:0) : x>>y); }
    if (op==CG_USHR) { if(y<0)exit(1); return yv_long(y>=64 ? 0 : (ylong)(ux>>y)); }
    fputs("bootstrap: unsupported operator\n",stderr); exit(1);
}
static Yv *cg_un(const char *op, Yv *a) {
    if (!strcmp(op,"!")) return yv_bool(!yv_truth(a));
    if (!strcmp(op,"-") && yv_tag(a)==Y_FLOAT) return yv_float(-yv_f(a));
    if (!strcmp(op,"-")) return yv_long((ylong)(0-(uint64_t)yv_l(a)));
    if (!strcmp(op,"~")) return yv_long(~yv_l(a));
    if (!strcmp(op,"+")) return a;
    fprintf(stderr,"bootstrap: unsupported unary operator %s\n",op);exit(1);
}

#include <unistd.h>
#ifndef _WIN32
#include <sys/wait.h>
#endif
#include <sys/stat.h>

static Yv *cg_io_status(const char *op, int ok) {
    if (ok) return yv_none();
    int code = errno ? errno : EIO;
    return yr(2,"operation",ys_cstr(op),"code",yv_long(-code));
}

// The checked-in seed calls cg_io_status and cg_close as optional errors.
// Newly generated callers wrap that status in the payload-free Result ABI.
static Yv *cg_void_result(Yv *error) {
    return yv_is_none(error) ? yr(1,"$ok",yv_long(0)) : yr(1,"error",error);
}

static Yv *cg_io_result(const char *op, Yv *value) {
    if (yv_is_none(value)) return yr(1,"error",cg_io_status(op,0));
    return yr(1,"value",value);
}

static Yv *cg_written(int ok, const Yv *data) {
    return cg_io_result("write",ok ? yv_long(yv_len(data)) : yv_none());
}

static Yv *cg_open_mode(Yv *name, Yv *how, ylong mode) {
    Yv *fd = fs_open_file(name,how,mode);
    return cg_io_result("open",yv_l(fd) < 0 ? yv_none() : yr(1,"fd",fd));
}

static Yv *cg_open(Yv *name, Yv *how) {
    return cg_open_mode(name,how,0644);
}

static Yv *cg_close(Yv *file) {
    ylong fd = yv_l(cg_field(file,"fd"));
    if (fd < 0) return yv_none();
    yr_set(file,"fd",yv_long(-1));
    return cg_io_status("close",yv_truth(fs_close_file(fd)));
}

static Yv *cg_seek(Yv *file, Yv *offset, Yv *whence) {
    ylong fd = yv_l(cg_field(file,"fd"));
    if (fd < 0) return yr(1,"error",yr(2,"operation",ys_cstr("seek"),"code",yv_long(-9)));
    int w = (int)yv_l(whence);
    int sw = w == 0 ? SEEK_SET : (w == 1 ? SEEK_CUR : (w == 2 ? SEEK_END : -1));
    if (sw < 0) return yr(1,"error",yr(2,"operation",ys_cstr("seek"),"code",yv_long(-22)));
    off_t pos = lseek((int)fd, (off_t)yv_l(offset), sw);
    return cg_io_result("seek", pos < 0 ? yv_none() : yv_long((ylong)pos));
}

static Yv *cg_mode(Yv *path, int follow) {
    struct stat st;
    ylong bits = follow ? (stat(path->u.s.p,&st) == 0 ? (ylong)st.st_mode : -1)
                        : fs_path_mode_itself(path);
    return cg_io_result("stat",bits < 0 ? yv_none() : yv_long(bits));
}

static Yv *cg_cwd(void) {
    char dir[4096];
    return cg_io_result("cwd",getcwd(dir,sizeof(dir)) ? ys_cstr(dir) : yv_none());
}

#ifndef _WIN32
extern char **environ;
#endif
/* env.entries(): what `cycc run` hands to the program. */
static Yv *cg_environ(void) {
    Yv *all = ya_rep(yv_none(), 0);
    for (char **e = environ; e && *e; ++e) ya_push(all, ys_cstr(*e));
    return all;
}

#ifdef _WIN32
/* _spawnv joins words with spaces. Quote each for the child's CRT parser. */
static char *cg_spawn_word(const char *s) {
    char *word = malloc(2 * strlen(s) + 3), *p = word;
    if (!word) return NULL;
    *p++ = '"';
    while (*s) {
        const char *start = s;
        while (*s == '\\') ++s;
        size_t n = (size_t)(s - start);
        if (!*s || *s == '"') n *= 2;
        while (n--) *p++ = '\\';
        if (*s == '"') *p++ = '\\';
        if (*s) *p++ = *s++;
    }
    *p++ = '"';
    *p = 0;
    return word;
}
#endif

/* Inherited stdio. Only process.shell is a script; never interpret compiler
 * arguments (paths, defines, etc.) as shell source. */
static Yv *cg_run_process(Yv *command) {
    ylong code = -1, sig = 0;
    const char *op = "spawn";
    int shell = yv_tag(command) == Y_STR;
    Yv *program = shell ? command : cg_field(command,"program");
    Yv *args = shell ? NULL : cg_field(command,"args");
    size_t count = shell ? 0 : args->u.a.len + 1;
    char **words = NULL;
    if (!shell) {
        words = calloc(count + 1, sizeof(*words));
        if (!words) goto failed;
        for (size_t i = 0; i < count; ++i) {
            Yv *word = i ? ya_get(args, (ylong)i - 1) : program;
            if (memchr(word->u.s.p, 0, word->u.s.n)) { errno = EINVAL; goto failed; }
#ifdef _WIN32
            words[i] = cg_spawn_word(word->u.s.p);
            if (!words[i]) goto failed;
#else
            words[i] = word->u.s.p;
#endif
        }
    }
#ifdef _WIN32
    code = shell ? (ylong)_spawnlp(_P_WAIT,"cmd.exe","cmd.exe","/d","/s","/c",program->u.s.p,NULL)
                 : (ylong)_spawnvp(_P_WAIT,program->u.s.p,(const char *const *)words);
    if (code < 0) goto failed;
#else
    pid_t pid = fork();
    if (pid < 0) goto failed;
    if (pid == 0) {
        if (shell) execl("/bin/sh", "/bin/sh", "-c", program->u.s.p, (char *)NULL);
        else execvp(program->u.s.p, words);
        _exit(127);
    }
    int status;
    op = "wait";
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) goto failed;
    }
    if (WIFEXITED(status)) code = WEXITSTATUS(status);
    if (WIFSIGNALED(status)) sig = WTERMSIG(status);
#endif
    Yv *result = yr(1,"value",yr(2,"code",yv_long(code),"signal",yv_long(sig)));
    goto done;
failed:
    result = yr(1,"error",yr(2,"operation",ys_cstr(op),"code",yv_long(-errno)));
done:
#ifdef _WIN32
    if (words) for (size_t i = 0; i < count; ++i) free(words[i]);
#endif
    free(words);
    return result;
}
typedef struct CgBuffer { Yv *array; unsigned char *data; size_t n, stride; struct CgBuffer *next; } CgBuffer;
static CgBuffer *cg_buffers;
static void cg_buffer_copy(CgBuffer *p, int from_kernel) {
    for (size_t i=0;i<p->n;++i) {
        if (from_kernel) {
            uint64_t v=0; memcpy(&v,p->data+i*p->stride,p->stride);
            if (yv_l(ya_get(p->array,(ylong)i)) != (ylong)v) ya_set(p->array,(ylong)i,yv_long((ylong)v));
        } else {
            uint64_t v=(uint64_t)yv_l(ya_get(p->array,(ylong)i));
            memcpy(p->data+i*p->stride,&v,p->stride);
        }
    }
}
static Yv *cg_address(Yv *array, Yv *index, size_t stride) {
    if(yv_tag(array)==Y_ARR && array->u.a.bytewise==2)
        return yv_long((ylong)(intptr_t)((unsigned char *)array->u.a.items+yv_l(index)));
    if(yv_tag(array)==Y_ARR && array->u.a.bytewise)stride=1;
    CgBuffer *p=cg_buffers;
    while(p && p->array!=array)p=p->next;
    if(!p) {
        p=calloc(1,sizeof(*p)); if(!p)exit(1);
        p->array=array;p->stride=stride;p->n=(size_t)yv_len(array);
        p->data=calloc(p->n?p->n:1,stride);if(!p->data)exit(1);
        p->next=cg_buffers;cg_buffers=p;
    }
    if(p->n!=(size_t)yv_len(array)){fputs("bootstrap: array grew after address was taken\n",stderr);exit(1);}
    cg_buffer_copy(p,0);
    return yv_long((ylong)(intptr_t)(p->data+yv_l(index)*stride));
}
static inline Yv *cg_load_integer(Yv *address, int width) {
    uint64_t bits = 0;
    memcpy(&bits, (const void *)(intptr_t)yv_l(address), abs(width) / 8);
    return yv_long(cg_low_bits((ylong)bits, width));
}
static Yv *cg_copy_fwd(Yv *dst,Yv *src,Yv *count) {
    unsigned char *d=(unsigned char *)(intptr_t)yv_l(dst);
    const unsigned char *s=(const unsigned char *)(intptr_t)yv_l(src);
    for(CgBuffer *p=cg_buffers;p;p=p->next) {
        uintptr_t lo=(uintptr_t)p->data,hi=lo+p->n*p->stride;
        if(((uintptr_t)d>=lo && (uintptr_t)d<hi) || ((uintptr_t)s>=lo && (uintptr_t)s<hi))cg_buffer_copy(p,0);
    }
    for(ylong i=0;i<yv_l(count);++i)d[i]=s[i];
    for(CgBuffer *p=cg_buffers;p;p=p->next)
        if((uintptr_t)d>=(uintptr_t)p->data && (uintptr_t)d<(uintptr_t)p->data+p->n*p->stride)cg_buffer_copy(p,1);
    return yv_long(0);
}
static Yv *cg_exe_path(Yv *buf, Yv *cap_v) {
    ylong cap = yv_l(cap_v);
    if (cap <= 0) return yv_long(-1);
    unsigned char *dst = (unsigned char *)(intptr_t)yv_l(buf);
#ifdef _WIN32
    return yv_long(-1);
#else
    ssize_t n = readlink("/proc/self/exe", (char *)dst, (size_t)cap);
    if (n <= 0) return yv_long(-1);
    for (CgBuffer *p = cg_buffers; p; p = p->next)
        if ((uintptr_t)dst >= (uintptr_t)p->data && (uintptr_t)dst < (uintptr_t)p->data + p->n * p->stride) cg_buffer_copy(p, 1);
    return yv_long((ylong)n);
#endif
}
static Yv *cg_syscall(size_t n,Yv **args) {
    ylong a[7]={0};
    if(n>7)exit(1);
    for(size_t i=0;i<n;++i) a[i]=yv_tag(args[i])==Y_STR?(ylong)(intptr_t)args[i]->u.s.p:yv_l(args[i]);
    for(CgBuffer *p=cg_buffers;p;p=p->next)cg_buffer_copy(p,0);
    errno=0;
#ifdef _WIN32
    ylong r=syscall(a[0],a[1],a[2],a[3],a[4],a[5],a[6]);
#else
    ylong r=a[0]==(cg_host_machine()==183 ? 220 : 57) ? (ylong)fork() : syscall(a[0],a[1],a[2],a[3],a[4],a[5],a[6]);
#endif
    if(r==-1)r=-errno;
    for(CgBuffer *p=cg_buffers;p;p=p->next)cg_buffer_copy(p,1);
    return yv_long((ylong)r);
}
/* Modes: foreach, some, all, map, filter, find. Re-read length after callbacks. */
static Yv *cg_iter(Yv *array,Yv *callback,int mode) {
    CgClosure *f=(CgClosure *)(intptr_t)yv_l(callback);
    Yv *out=(mode==3 || mode==4)?yav(0):yv_none();
    for(ylong i=0;i<yv_len(array);++i) {
        Yv *value=cg_index(array,yv_long(i));
        Yv *args[2]={value,yv_long(i)};
        Yv *r=cg_call(callback,f->arity,args);
        if(mode==1 && yv_truth(r))return yv_bool(1);
        if(mode==2 && !yv_truth(r))return yv_bool(0);
        if(mode==5 && yv_truth(r))return value;
        if(mode==3 || (mode==4 && yv_truth(r)))ya_push(out,mode==3?r:value);
    }
    return mode==1 || mode==2 ? yv_bool(mode==2) : out;
}
static Yv *cg_sort(Yv *array,Yv *callback,int copy) {
    Yv *out=copy?ya_slice(array,0,yv_len(array)):array;
    for(ylong i=1;i<yv_len(out);++i) {
        Yv *key=cg_index(out,yv_long(i));
        ylong j=i-1;
        while(j>=0) {
            Yv *prev=cg_index(out,yv_long(j));
            Yv *args[2]={prev,key};
            if(yv_l(cg_call(callback,2,args))<=0)break;
            ya_set(out,j+1,prev);
            --j;
        }
        ya_set(out,j+1,key);
    }
    return copy?out:yv_none();
}
static Yv *cg_pop(Yv *a) {
    if(yv_tag(a)!=Y_ARR || a->u.a.len==0){fputs("bootstrap: pop of empty array\n",stderr);exit(1);}
    Yv *v=ya_get(a,(ylong)a->u.a.len-1);--a->u.a.len;return v;
}
static Yv *cg_remove_span(Yv *a, ylong i, ylong count) {
    if (yv_tag(a) != Y_ARR || i < 0 || count < 0 || i > yv_len(a) || count > yv_len(a) - i) {
        fputs("bootstrap: remove range out of bounds\n", stderr);
        exit(1);
    }
    Yv *removed = ya_slice(a, i, i + count);
    if (count) {
        for (ylong j = i + count; j < yv_len(a); ++j) ya_set(a, j - count, ya_get(a, j));
        a->u.a.len -= (size_t)count;
    }
    return removed;
}
static Yv *cg_remove(Yv *a,Yv *idx) {
    if (yv_tag(a) == Y_REC) {
        const char *key = cg_map_key(idx);
        for (size_t i = 0; i < a->u.r.len; ++i) {
            if (strcmp(a->u.r.keys[i], key)) continue;
            Yv *value = a->u.r.vals[i];
            size_t last = --a->u.r.len;
            char **keys = a->u.r.keys;
            Yv **vals = a->u.r.vals;
            memmove(keys+i, keys+i+1, (last-i)*sizeof(*keys));
            memmove(vals+i, vals+i+1, (last-i)*sizeof(*vals));
            keys[last] = NULL;
            vals[last] = NULL;
            return value;
        }
        return yv_none();
    }
    if(yv_tag(a)!=Y_ARR){fputs("bootstrap: remove of non-array\n",stderr);exit(1);}
    ylong i=yv_l(idx);
    if(i<0 || (size_t)i>=a->u.a.len){fputs("bootstrap: remove index out of bounds\n",stderr);exit(1);}
    Yv *v=ya_get(a,i);
    for(size_t j=(size_t)i+1;j<a->u.a.len;++j)ya_set(a,(ylong)(j-1),ya_get(a,(ylong)j));
    --a->u.a.len;return v;
}
static Yv *cg_reduce(Yv *a,Yv *callback,Yv *value) {
    CgClosure *f=(CgClosure *)(intptr_t)yv_l(callback);
    for(ylong i=0;i<yv_len(a);++i){Yv *args[3]={value,cg_index(a,yv_long(i)),yv_long(i)};value=cg_call(callback,f->arity,args);}
    return value;
}
static Yv *cg_find(Yv *a,Yv *v) {
    for(ylong i=0;i<yv_len(a);++i)if(cg_equal(cg_index(a,yv_long(i)),v))return yv_long(i);
    return yv_long(-1);
}
