// scratch: fs.write_* with a mode on a device succeeds (no mode to set); a regular file still gets it.
import fs;
import io;


let b: [byte] = [1, 2, 3];
println((if let { value: _ } = (fs.write("/dev/null", b, 493)) { true } else { false }), " ", (if let { value: _ } = (fs.write_text("/dev/null", "x", 420)) { true } else { false }));
println((if let { value: _ } = (fs.write("f.bin", b, 493)) { true } else { false }), " ", (if let { value: _v } = (fs.mode("f.bin")) { some(_v) } else { none })! & 511);
println((if let { value: _ } = (fs.write("no/such/dir/f", b, 493)) { true } else { false }));
fs.remove_file("f.bin");
