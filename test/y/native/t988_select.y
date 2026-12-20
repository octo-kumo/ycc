import { Item as Kind, inspect, Fd } from "./devices.y";
let x: Kind = Kind.Mount { id: Fd(9) };
print(inspect(x));
match x {
    Kind.Disk => print("disk"),
    Kind.Mount m => { m.id = Fd(10); }
};
print(inspect(x));
