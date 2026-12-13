import json;
type Raw = { address: *long };
let x = 1;
print(json.encode<Raw>({address: &x})); // expect-error: unsupported JSON conversion type
