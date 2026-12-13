import process;
process.run(process.command("echo", ["pwned > /dev/null; echo injected"]));