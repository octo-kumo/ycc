import process;
print(process.succeeded(process.run(process.shell("printf child"))));
print(process.succeeded(process.run(process.shell("exit 7"))));
print(process.succeeded(process.command("/usr/bin/test", ["a b'$\\\"", "=", "a b'$\\\""]).run()));
