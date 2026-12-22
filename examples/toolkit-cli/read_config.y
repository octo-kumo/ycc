import fs;
import io;
import json;

const MAX_BYTES = 1048576;
type Config = { name: str };

def fail(path: str, message: str) -> long {
    eprint(path + ": " + message + "\n");
    1
};

def main(command: [str]) -> long {
    if (len(command) != 2) { eprint("usage: read-config FILE\n"); return 2; };
    let path = command[1];
    let text = "";
    match fs.read_text(path, MAX_BYTES) {
        io.Text input => { text = input.value; },
        io.Err f => {
            let err = f.error;
            if (err.code == io.LIMIT) { return fail(path, "input exceeds " + MAX_BYTES as str + " bytes"); };
            return fail(path, "cannot " + err.operation + " (OS error " + err.code as str + ")");
        }
    };
    match json.parse(text) {
        json.Failure f => fail(path, "invalid JSON at byte " + f.error.start as str + ": " + f.error.message),
        json.Document doc => {
            match json.decode<Config>(doc.value) {
                Ok<Config> config => { println(config.value.name); 0 },
                Err<json.DecodeError> f => {
                    let kind = if (f.error.expected == "str") { "a string" } else { "an object" };
                    fail(path, f.error.path + " must be " + kind)
                }
            }
        }
    }
};

region { exit(main(argv())); }
