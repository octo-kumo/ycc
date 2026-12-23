// scratch
// Each directory listing is independent. Later calls must not modify
// earlier results, even if one fails.
import fs;
import io;
let a = (if let { value: _v } = (fs.list_dir(".")) { some(_v) } else { none });
let b = (if let { value: _v } = (fs.list_dir(".")) { some(_v) } else { none });
let same = a == b;
println(same);
let c = (if let { value: _v } = (fs.list_dir(".")) { some(_v) } else { none });
println(a == c);
// A failed directory open does not affect the next successful listing.
println((if let { value: _v } = (fs.list_dir("no such directory here")) { some(_v) } else { none }) == none);
let d = (if let { value: _v } = (fs.list_dir(".")) { some(_v) } else { none });
println(d != none);

// Inspect the contents rather than just counting entries. Threads reading
// different directories must never see each other's names.
def check_names(dir: str, expected: [str]) -> long {
    for i in 0..16 {
        let got = (if let { value: _v } = (fs.list_dir(dir)) { some(_v) } else { none });
        if (got == none || got! != expected) { return 0; };
    };
    1
};
fs.make_dir("first");
fs.make_dir("second");
fs.write_text("first/alpha", "");
fs.write_text("second/beta", "");
fs.write_text("second/gamma", "");
let left = spawn { check_names("first", ["alpha"]) };
let right = spawn { check_names("second", ["beta", "gamma"]) };
println(join left, " ", join right);
