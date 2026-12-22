import process;
// readline() buffers stdin, but run() first gives the unread part back
// (stdin here is a file, so it can seek): each child reads on from the
// line after the last one we returned, and we carry on after whatever the
// child consumed. On a pipe the buffered lines would stay ours instead.
let a = readline();
println("parent: " + a!);
process.run(process.shell("read x; echo \"child: $x\""));
let b = readline();
println("parent: " + b!);
process.run(process.shell("read x; read y; echo \"child: $x $y\""));
let c = readline();
println("parent: " + c!);
let d = readline();
if (d == none) { println("parent: none"); } else { println("parent: unexpected " + d!); };
