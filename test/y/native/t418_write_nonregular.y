// scratch: fs.write_* with a mode on a device succeeds (no mode to set); a regular file still gets it.
import fs;
import io;

let b: [byte] = [1, 2, 3];
println(io.succeeded(fs.write("/dev/null", b, 493)), " ", io.succeeded(fs.write_text("/dev/null", "x", 420)));
println(io.succeeded(fs.write("f.bin", b, 493)), " ", io.count_option(fs.mode("f.bin"))! & 511);
println(io.succeeded(fs.write("no/such/dir/f", b, 493)));
fs.remove_file("f.bin");
