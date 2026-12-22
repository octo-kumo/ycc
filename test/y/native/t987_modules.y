import devices from "./devices.y";
let x: devices.Item = devices.Item.Mount { id: devices.Fd(9) };
println(devices.inspect(x));
match x {
    devices.Item.Disk => println("disk"),
    devices.Item.Mount m => { m.id = devices.Fd(10); }
};
println(devices.inspect(x));
