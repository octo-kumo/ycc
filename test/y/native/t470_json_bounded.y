import json;

def show(input: str, limit: long) -> void {
    match json.parse(input, limit) {
        json.Document doc => println(json.stringify(doc.value)),
        json.Failure f => println(f.error.message, " ", f.error.start, " ", f.error.end)
    };
};

show("[1,2]", 5);
show("[1,2]", 4);
show("[1,", 9);
show("\"" + chr(192) + chr(175) + "\"", 4);
show("\"é\"", 4);
show("\"é\"", 3);
show("null", -1);
show("tru", 3);
show("\"\\q\"", 4);
