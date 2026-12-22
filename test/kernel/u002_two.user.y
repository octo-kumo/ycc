// Two processes of ONE image: argv[0] tells them apart, and what makes them
// two is an address space each.
let a = argv();
print("process ");
print(a[0]);
print("\n");
