// Embedded compiler version string supplied at build time with -D YCC_VERSION=TAG.
#{
    let raw = ycc_define("YCC_VERSION") ?? "dev";
    let clean = "";
    for i in 0..len(raw) {
        let c = raw[i];
        let ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
            || c == '.' || c == '_' || c == '-';
        if (ok) { clean += c; };
    };
    if (len(clean) == 0) { clean = "dev"; };
    "def version() -> str { " + ycc_quote(clean) + " };\nexport { version };\n"
}#
