// Pure slash-separated paths. No filesystem access or resolution of . and .. .

export { dirname, basename, extension, stem, join };

def trimmed(p: str) -> str {
    let n = len(p);
    while (n > 1 && byte_at(p, n - 1) == 47) { n -= 1; };
    if (n == len(p)) { p } else { p[:n] }
};

/** Parent directory, or . when there is no directory component. */
def dirname(p: str) -> str {
    let q = trimmed(p);
    let cut = q.last_index_of("/");
    if (cut < 0) { "." } else if (cut == 0) { "/" } else { q[:cut] }
};

/** Last component, ignoring trailing slashes except at the root. */
def basename(p: str) -> str {
    let q = trimmed(p);
    let cut = q.last_index_of("/");
    if (cut < 0 || q == "/") { q } else { q[cut + 1:] }
};

/** Last extension, without the dot. A leading dot is part of the name. */
def extension(p: str) -> str {
    let b = basename(p);
    let dot = b.last_index_of(".");
    if (dot <= 0) { "" } else { b[dot + 1:] }
};

def stem(p: str) -> str {
    let b = basename(p);
    let dot = b.last_index_of(".");
    if (dot <= 0) { b } else { b[:dot] }
};

/** Join two components. An absolute second path replaces the first. */
def join(a: str, b: str) -> str {
    if (len(a) == 0 || b.starts_with("/")) { b }
    else if (len(b) == 0) { a }
    else if (a.ends_with("/")) {
        let base = trimmed(a);
        if (base == "/") { base + b } else { base + "/" + b }
    }
    else { a + "/" + b }
};
