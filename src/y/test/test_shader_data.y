import shader from "../shader_data.y"
import std.zlib;

test resources {
    assert shader.shader_resource("void main(){}") == "void main(){}"
    let lines: [str] = ["float local(vec3 n){return dot(n,n);}\n"; 10]
    let text = join(lines, "")
    let stored = shader.shader_resource(text)
    assert stored.starts_with("\x00YSH1") && len(stored) < len(text)
    if let { value: decoded } = zlib.inflate(bytes(stored[5:]), len(text)) {
        assert from_bytes(decoded) == text
    } else { assert false }
}

test templates {
    let source = "#version 300 es\n  #define F ( a + b )\n\t// ordinary text\n// SKY_FUNCTION\n  // CLOUD_FUNCTION\n// SURFACE_FUNCTION\n// REFLECTIVE_PASS\n  float   x = max(a, b); // note\n"
    assert shader.shader_data(source) == "#version 300 es\n  #define F ( a + b )\n\n// SKY_FUNCTION\n  // CLOUD_FUNCTION\n// SURFACE_FUNCTION\n// REFLECTIVE_PASS\nfloat x=max(a,b);\n"
    assert shader.shader_data("  // gone\n@@@@@@@@\n\n  a = b;") == "\n@@@@@@@@\n\na=b;"
    assert shader.shader_data("") == ""
}

test tokens {
    for pair in ["+ +", "- -", "/ /", "/ *", "& &", "= =", "> >", "< =", "a b", "1 .5", "1e +2", "1E -2", "1.2e-3"] {
        assert shader.shader_data("  " + pair + "   ") == pair, pair
    }
}

test literals {
    let source = "vec4( 0.0000, 1.0, 0.2500, -0.500 ) + vec4(.0, 1e-5, 2.0E+3, 0.1f)"
    assert shader.shader_data(source) == "vec4(0.,1.,.25,-.5)+vec4(0.,1e-5,2.0E+3,0.1f)"
    assert shader.shader_data("0x7feb352du >> 16") == "0x7feb352du>>16"
}

test private_names {
    let head = "#version 300 es\n#define A 1.\n#define GET(value) value+scale\nuniform vec4 u_data[2];\n"
    let body = "float shade(float inputValue){float scale=u_data[0].w;return GET(inputValue)+inputValue;}\n"
    let code = shader.shader_data(head + body)
    assert code == head + "float shade(float B){float scale=u_data[0].w;return GET(B)+B;}\n"
    // A spelling that occurs globally or as a member is never a private name.
    let fields = "struct Light{vec3 tint;};\nfloat gain;\nvoid main(){vec3 tint;float gain;tint.x=gain;}\n"
    assert shader.shader_data(fields) == fields
    let grouped = "void main(){float first=max(1.,external),second=first;gl_FragDepth=second;}\n"
    assert shader.shader_data(grouped) == grouped.replace("first", "A").replace("second", "B")
    // Both alternatives open the same block; the next declaration is global.
    let branches = "void main(){\n#ifdef TEST\nwhile(true){\n#else\nif(false){\n#endif\nfloat localValue=1.;\n}}\nfloat visible;"
    assert shader.shader_data(branches) == branches.replace("localValue", "A")
    let ui = "#ifdef METAL\nvoid main(){float multiBackend=1.0;}\n#endif\n"
    assert shader.shader_data(ui) == ui
}

test closed_stage {
    let version = "#version 300 es\n"
    let body = "void main(){vec4 a=vec4(0.);a+=vec4(1.);a+=vec4(2.);a+=vec4(3.);a+=vec4(4.);a+=vec4(5.);a+=vec4(6.);}\n"
    let code = shader.shader_data(version + body)
    assert code == version + "#define A vec4\n#line 2\n" + body.replace("vec4", "A")
    assert len(code) < len(version + body)
    let hook = version + "// SURFACE_FUNCTION\n" + body
    assert shader.shader_data(hook) == hook
    let numbered = version + "const int line=__LINE__;\n" + body
    assert shader.shader_data(numbered) == numbered
}

test unsupported {
    for special in ["/* comment */", "\"text // inside\"", "'X'", "\\\nnext"] {
        let source = "  float  a = 1.; // keep\n" + special
        assert shader.shader_data(source) == source
    }
}
