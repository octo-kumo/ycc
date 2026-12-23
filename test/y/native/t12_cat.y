// A pure-Y cat; neither borrowed standard stream is closed.
import fs;
import io;
match io.copy(fs.stdout(), fs.stdin()) {
    { value: _ } => { },
    { error: _ } => { exit(1); }
};
