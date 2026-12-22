// flags: --gc=never
import json;

type User = { name: str, age: long, nickname?: str };
def main() -> long {
    let user: User = { name: "Ada", age: 36 };
    let text = json.stringify(user);
    match json.parse(text) {
        json.Document doc => {
            match json.decode<User>(doc.value) {
                Ok<User> row => println(row.value.name, " ", row.value.age, " ", row.value.nickname == none),
                Err<json.DecodeError> e => println(e.error.path)
            };
        },
        json.Failure err => println(err.error.message)
    };
    0
};
region { exit(main()); }
