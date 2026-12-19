// expect-error: 'remember' may keep a reference or grow memory outside the region
let saved: [str] = [];
def remember(s: str) -> bool? { saved += s; some(true) };
convert str to bool = remember;
region {
    let flag = "yes" to bool;
    print(flag!);
};
print(len(saved));
