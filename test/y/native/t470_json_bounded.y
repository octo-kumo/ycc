import json;

def show(input: str, limit: long) -> void {
    match json.parse_bounded(input, limit) {
        json.Document doc => print(json.stringify_val(doc.value, 0)),
        json.ParseFailure err => print(err.message, " ", err.start, " ", err.end),
        json.InputLimit cap => print("limit ", cap.max_bytes)
    };
};

show("[1,2]", 5);
show("[1,2]", 4);
show("[1,", 9);
show("\"" + chr(192) + chr(175) + "\"", 4);
show("\"é\"", 4);
