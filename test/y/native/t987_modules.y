import devices from "./devices.y";
let x: devices.Item = devices.Item.Mount { id: devices.Fd(9) };
print(devices.inspect(x));
match x {
    devices.Item.Disk => print("disk"),
    devices.Item.Mount m => { m.id = devices.Fd(10); }
};
print(devices.inspect(x));
