// Host operations keep their ABI when the compiler changes its output target.
// The runtime answers the architecture and OS of this executable, including in meta.
ndef y_host_machine() -> long = "y_host_machine";
ndef y_host_os() -> long = "y_host_os";
ndef raw_exe_path(buf: *byte, cap: long) -> long = "y_os_exe_path";

def is_arm() -> bool { y_host_machine() == 183 };
def is_windows() -> bool { y_host_os() == 1 };
// The default target OS name remains "linux"; os_name() reports the actual host OS.
def name() -> str { "linux" };
def os_name() -> str { if (is_windows()) { "win" } else { "linux" } };
def arch() -> str { if (is_arm()) { "aarch64" } else { "x64" } };

def exe_path() -> str {
    let buf: [byte; 4096] = [0; 4096];
    let n = raw_exe_path(&buf[0], 4096);
    if (n <= 0) { "" } else { from_bytes(buf[0:n]) }
};

// The compiler's small set of Linux calls, named by their shared IR identities.
let host_numbers = [0, 1, 3, 8, 22, 33, 39, 57, 61, 62, 72, 79, 109, 257, 271, 302, 319, 322, 59];
let arm_numbers = [63, 64, 57, 62, 59, 24, 172, 220, 260, 129, 25, 17, 154, 56, 73, 261, 279, 281, 221];

def nr(n: long) -> long {
    if (!is_arm()) { return n; };
    for i in 0..len(host_numbers) { if (host_numbers[i] == n) { return arm_numbers[i]; }; };
    -1
};

def readlink(path: str, buf: *byte, size: long) -> long {
    if (is_arm()) { syscall(78, -100, path, buf, size) }
    else { syscall(89, path, buf, size) }
};

def mkdir(path: str, mode: long) -> long {
    if (is_arm()) { syscall(34, -100, path, mode) }
    else { syscall(83, path, mode) }
};
export { is_arm, is_windows, name, os_name, arch, exe_path, nr, readlink, mkdir };
