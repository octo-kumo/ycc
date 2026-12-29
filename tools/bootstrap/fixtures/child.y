import process;
print(process.succeeded(process.run(process.shell("printf child"))));
print(process.succeeded(process.run(process.shell("exit 7"))));
