// env.get(name): the value of an environment variable from the process's
// start-up environment (/proc/self/environ), or none. Names match whole: a
// prefix of a variable's name, or the empty name, is not it.
import env;
println(env.get("YCC_NO_SUCH_VARIABLE_Q"));
println(env.get("PAT"));
println(env.get(""));
let any = env.get("PATH") != none || env.get("HOME") != none || env.get("PWD") != none;
println(any);
let p = env.get("PATH");
if let str v = p { println(len(v) > 0); } else { println(true); };
