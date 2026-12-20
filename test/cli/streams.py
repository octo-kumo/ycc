"""Check the CLI's output streams and status independently."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

compiler = sys.argv[1]
with tempfile.TemporaryDirectory() as tmp:
    src = Path(tmp, "probe.y")
    for flags in ([], ["--diagnostics=json"]):
        for code, command, status, output, expected in [
            ("def f() { let unused = 1; }; f();", "check", 0, "", "unused"),
            ("let x: long = true;", "check", 1, "", "expected long"),
            ("def f() -> long { let t = spawn { 7 }; join t }; exit(f());", "check", 1, "", "spawn"),
            ("let x: long? = none; print(x!);", "run", 1, "", "unwrap of none"),
            ('print("ok");', "run", 0, "ok\n", ""),
        ]:
            if flags and command == "run":
                continue  # JSON is a check-only option.
            src.write_text(code)
            result = subprocess.run([compiler, command, *flags, src], capture_output=True, text=True)
            assert (result.returncode, result.stdout) == (status, output), result
            message = result.stderr
            if flags and command == "check":
                message = json.loads(message)["message"]
            assert expected in message and bool(expected) == bool(message), result

    fixture = Path(__file__).resolve().parents[1] / "y/native/t427_strict_heap.y"
    for level in ("default", "extra", "heap", "all"):
        result = subprocess.run(
            [compiler, "check", "--gc=auto", "-W", level, fixture],
            capture_output=True, text=True,
        )
        assert result.returncode == 0 and result.stdout == "", result
        assert ("warning: heap:" in result.stderr) == (level in ("heap", "all")), result
