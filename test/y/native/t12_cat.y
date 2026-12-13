// A pure-Y cat; neither borrowed standard stream is closed.
import fs;
import io;
match io.copy(fs.stdout(), fs.stdin()) {
    io.Count => { },
    io.Err => { exit(1); }
};
