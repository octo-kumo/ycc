import json;

type Item = { name: str, enabled: bool };
type Envelope = { data: [Item], note?: str, counts: {str => byte} };
type Decoded = { value: Envelope };
type Failed = { error: json.DecodeError };

let calls = 0;
def document() -> json.Val {
    calls++;
    let name = "Ada";
    let values: [Item] = [{ name: name, enabled: true }];
    json{data: values, counts: {units: 255}, extra: 42}
};

def show(v: json.Val) -> void {
    match json.decode<Envelope>(v) {
        Decoded {value} => {
            print(value.data[0].name, " ", value.data[0].enabled, " ", value.note == none);
            let encoded = json.encode<Envelope>(value);
            print(json.as_str(encoded.data![0]!["name"]!)!);
            print(json.stringify(value));
            print(json.stringify(json.encode(value)) == json.stringify(encoded));
        },
        Failed {error} => print(error.path, " expected ", error.expected)
    };
};
show(document());
print(calls);
show(json{data: [{name: "a", enabled: 1}], counts: {}});
show(json{data: [{enabled: false}], counts: {}});
show(json{data: [], counts: {units: 256}});
show(json{data: [], note: false, counts: {}});
show(json{data: [], counts: {units: -1}});
