type View = { values: [long] };
convert [long] to View = view;
def view(values: [long]) -> View? {
    if (len(values) == 0) { return none; };
    values[0]++;
    some({ values: values })
};
let data = [10];
let v = (data to View)!;
println(data[0]);
v.values[0] = 42;
let empty: [long] = [];
println(data[0], " ", empty to View == none);
