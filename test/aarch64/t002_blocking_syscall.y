// flags: --gc=always
import memstat;
// The reader's raw ARM read must publish its stack while a peer collects.
let fds: [long; 1] = [0];
println(syscall(59, &fds[0], 0));
let ready = sem(0);
let reader = spawn {
    let text = "still live";
    let buf: [byte] = [0];
    post ready;
    let n = syscall(63, fds[0] & 0xffffffff, &buf[0], 1);
    text + n as str + buf[0] as str
};
wait ready;
sleep(10);
let total = 0;
for i in 0..1500000 {
    let s = "garbage-" + i as str;
    total += s.length;
};
println(total);
println(memstat.rss_kb() < 65536);
let go: [byte] = [65];
println(syscall(64, fds[0] >>> 32, &go[0], 1));
println(join reader);
println(syscall(57, fds[0] & 0xffffffff));
println(syscall(57, fds[0] >>> 32));
