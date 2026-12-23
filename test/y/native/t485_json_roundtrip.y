// flags: --gc=never
import json;

type User = { name: str, age: long, nickname?: str };
def main() -> long {
    let user: User = { name: "Ada", age: 36 };
    let text = json.stringify(user);
    match json.parse(text) {
        { value: doc } => {
            match json.decode<User>(doc) {
                Ok<User> row => println(row.value.name, " ", row.value.age, " ", row.value.nickname == none),
                Err<json.DecodeError> e => println(e.error.path)
            };
        },
        { error: err } => println(err.message)
    };
    0
};
region { exit(main()); }
