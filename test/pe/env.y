// env.get on Windows reads the process's own environment block; pe-gate sets
// YTEST_ENV and checks the answers.
import std.env;
println(env.get("YTEST_ENV"));
println(env.get("YTEST_ENV_NOT_SET"));
println(env.get("YTEST_ENV_UTF"));
println(env.get("YTEST_ENV_EMPTY"));
