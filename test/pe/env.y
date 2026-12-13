// env.get on Windows reads the process's own environment block; pe-gate sets
// YTEST_ENV and checks the answers.
import std.env;
print(env.get("YTEST_ENV"));
print(env.get("YTEST_ENV_NOT_SET"));
print(env.get("YTEST_ENV_UTF"));
print(env.get("YTEST_ENV_EMPTY"));
