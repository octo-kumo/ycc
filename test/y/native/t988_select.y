import { Item as Kind, inspect, Fd } from "./devices.y";
let x: Kind = Kind.Mount { id: Fd(9) };
println(inspect(x));
match x {
    Kind.Disk => println("disk"),
    Kind.Mount m => { m.id = Fd(10); }
};
println(inspect(x));
