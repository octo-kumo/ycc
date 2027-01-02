// Windows x64 launcher. Leave image loading to Windows: extract to a new
// directory, start the original PE normally, then remove only what we made.
import std.struct;
import std.zlib;
import { frame_size, decode_body } from "./packstub_lz.y";

// The runtime's Win64 bridge needs at least four argument slots. All names
// below are kernel32 exports. Keep paths and the command line UTF-16 throughout.
def win(name: str, args: [long]) -> long {
    let fn = os_call("y_os_gui_sym", "kernel32.dll\x00", name + "\x00");
    if !fn { return 0 }
    while len(args) < 4 { args += 0 }
    os_call("y_os_gui_call", fn, &args[0], len(args))
}

def read_end(file: long, count: long, skip: long) -> [byte] {
    if !win("SetFilePointerEx", [file, -count - skip, 0, 2]) { return [] }
    let data = struct.zeros(count);
    let got = [0];
    if !win("ReadFile", [file, ptr_addr(&data[0]), count, ptr_addr(&got[0]), 0]) || got[0] != count { return [] }
    data
}

// PE adds a CRC-32 immediately before the standard YCCPACK2 body. Verify
// before creating any files, including for the uncompressed store method.
def unpack() -> [byte] {
    let name = struct.zeros(65536);
    let size = win("GetModuleFileNameW", [0, ptr_addr(&name[0]), 32768]);
    if !size || size >= 32768 { return [] }
    let file = win("CreateFileW", [ptr_addr(&name[0]), 0x80000000, 5, 0, 3, 0x80, 0]);
    if !file || file == -1 { return [] }
    defer win("CloseHandle", [file]);
    let n = frame_size(read_end(file, 16, 0));
    if n < 5 { return [] }
    let packet = read_end(file, n + 4, 16);
    if len(packet) != n + 4 || struct.le32(packet, 5) > 99999999 { return [] }
    let why = [""];
    let img = decode_body(packet[4:], why);
    if !len(img) || zlib.crc32(img) != struct.le32(packet, 0) { return [] }
    img
}

def child(path: long) -> long {
    // lpApplicationName names the temporary file. lpCommandLine is the
    // caller's original command line, including argv[0] and all quoting.
    // CreateProcessW may edit its buffer; never pass the system's copy.
    let cmd = win("GetCommandLineW", []);
    let copy = struct.zeros(65536);
    if !cmd || !win("lstrcpynW", [ptr_addr(&copy[0]), cmd, 32768]) { return -1 }
    let startup: [long; 13] = [0; 13];
    startup[0] = 104; // sizeof(STARTUPINFOW)
    // Preserve redirected handles as well as ordinary console I/O.
    for i in 0..3 { startup[10 + i] = win("GetStdHandle", [-10 - i]) }
    if startup[10] || startup[11] || startup[12] {
        startup[7] = 0x100 << 32; // STARTF_USESTDHANDLES, dwFlags at offset 60
    }
    let info: [long; 3] = [0; 3]; // PROCESS_INFORMATION
    if !win("CreateProcessW", [path, ptr_addr(&copy[0]), 0, 0, 1, 0, 0, 0, ptr_addr(&startup[0]), ptr_addr(&info[0])]) {
        return -1
    }
    win("CloseHandle", [info[1]]);
    defer win("CloseHandle", [info[0]]);
    let status = [0];
    if win("WaitForSingleObject", [info[0], 0xffffffff]) != 0 || !win("GetExitCodeProcess", [info[0], ptr_addr(&status[0])]) {
        return -1
    }
    status[0]
}

// Append an ASCII suffix to a UTF-16 prefix (not including the NUL).
def suffix(prefix: [byte], text: str) -> [byte] {
    let path = prefix[:];
    for c in text { path += c; path += 0 }
    path += 0;
    path += 0;
    path
}

def cleanup(op: str, path: [byte]) -> void {
    if !win(op, [ptr_addr(&path[0])]) { eprintln("ycpack: temporary cleanup failed: ", op) }
}

def launch(img: [byte]) -> long {
    let buf = struct.zeros(522);
    let n = win("GetTempPathW", [261, ptr_addr(&buf[0])]);
    if !n || n >= 261 { return -1 }
    let base = buf[:2 * n];
    let prefix = "ycpack-" + win("GetCurrentProcessId", []) as str + "-";
    for i in 0..32 {
        let dir = suffix(base, prefix + i as str);
        if !win("CreateDirectoryW", [ptr_addr(&dir[0]), 0]) { continue }
        defer cleanup("RemoveDirectoryW", dir);
        let path = suffix(dir[:len(dir) - 2], "\\app.exe");
        // GENERIC_WRITE, no sharing, CREATE_NEW: never truncate an existing file.
        let file = win("CreateFileW", [ptr_addr(&path[0]), 0x40000000, 0, 0, 1, 0x80, 0]);
        if !file || file == -1 { return -1 }
        defer cleanup("DeleteFileW", path);
        let wrote = [0];
        let ok = win("WriteFile", [file, ptr_addr(&img[0]), len(img), ptr_addr(&wrote[0]), 0]);
        if !win("CloseHandle", [file]) || !ok || wrote[0] != len(img) { return -1 }
        return child(ptr_addr(&path[0]))
    };
    -1
}

def main() -> long {
    let image = unpack();
    if !len(image) { eprintln("ycpack: invalid or unreadable payload"); return 1 }
    let code = launch(image);
    if code < 0 { eprintln("ycpack: cannot extract or run the payload"); return 1 }
    code
}

// Nothing escapes the launcher, including decompression scratch.
region { exit(main()); }
