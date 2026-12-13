// env.get(name): the value of an environment variable from the process's
// start-up environment (/proc/self/environ), or none. Names match whole: a
// prefix of a variable's name, or the empty name, is not it.
import env;
print(env.get("YCC_NO_SUCH_VARIABLE_Q"));
print(env.get("PAT"));
print(env.get(""));
let any = env.get("PATH") != none || env.get("HOME") != none || env.get("PWD") != none;
print(any);
let p = env.get("PATH");
if let str v = p { print(len(v) > 0); } else { print(true); };
