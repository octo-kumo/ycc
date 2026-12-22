import json;

let place = { city: "Oslo", floor: 4 };
let doc = json{people: [{address: place}], empty: null};
println(doc.people![0]!.address!.city != none);
println(doc["empty"] != none, " ", doc.missing == none, " ", doc.people![2] == none);
