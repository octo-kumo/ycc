import fs;
import json;

const MAX_BYTES = 1048576;
type Config = { name: str };
type ConfigError = { message: str };
type ConfigResult = Config | ConfigError;

def failed(message: str) -> ConfigResult {
    let error: ConfigError = { message: message };
    error
};

def decode(text: str) -> ConfigResult {
    match json.parse_bounded(text, MAX_BYTES) {
        json.Document doc => {
            if let some(field) = json.field(doc.value, "name") {
                if let some(name) = json.as_str(field) {
                    let config: Config = { name: name };
                    return config;
                };
            };
            failed("$.name must be a string")
        },
        json.ParseFailure err => failed("invalid JSON at byte " + tostring(err.start) + ": " + err.message),
        json.InputLimit limit => failed("input exceeds " + tostring(limit.max_bytes) + " bytes")
    }
};

def load(path: str) -> ConfigResult {
    match fs.read_text(path, MAX_BYTES) {
        fs.FileText input => decode(input.text),
        fs.FileLimit limit => failed("input exceeds " + tostring(limit.max_bytes) + " bytes"),
        fs.IoError err => failed("cannot " + err.operation + " (OS error " + tostring(err.code) + ")")
    }
};

def main(command: [str]) -> long {
    if (len(command) != 2) { eputs("usage: read-config FILE\n"); return 2; };
    let path = command[1];
    match load(path) {
        Config config => { print(config.name); 0 },
        ConfigError err => { eputs(path + ": " + err.message + "\n"); 1 }
    }
};

exit(main(argv()));
