// expect-error: duplicate checked conversion str to bool
import json;
def parse(s: str) -> bool? {
    let value: json.Val = json.str(s);
    json.as_bool(value)
};
convert str to bool = parse;
convert str to bool = parse;
