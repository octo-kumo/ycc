// Only host primitives and operations implemented by the boxed C runtime
// belong here. Other calls use the normal Y closure convention.
const CG_NATIVE = {
    "y_host_machine": "yv_long(cg_host_machine())", "y_host_os": "yv_long(cg_host_os())",
    "y_os_exe_path": "cg_exe_path(args[0],args[1])", "y_bytes_zero": "ya_bytes_zero(yv_l(args[0]))",
    "y_copy_fwd": "cg_copy_fwd(args[0],args[1],args[2])",
    "y_num_min": "cg_num_min(args[0],args[1])", "y_num_max": "cg_num_max(args[0],args[1])",
    "y_num_abs": "cg_num_abs(args[0])", "y_num_clamp": "cg_num_clamp(args[0],args[1],args[2])",
    "y_num_umin": "cg_num_umin(args[0],args[1])", "y_num_umax": "cg_num_umax(args[0],args[1])",
    "y_num_uclamp": "cg_num_uclamp(args[0],args[1],args[2])",
    "y_num_fmin": "cg_num_fmin(args[0],args[1])", "y_num_fmax": "cg_num_fmax(args[0],args[1])",
    "y_num_fabs": "cg_num_fabs(args[0])", "y_num_fclamp": "cg_num_fclamp(args[0],args[1],args[2])"
};

// $0, $1, ... are temporaries, never unevaluated arguments.
const CG_METHODS = {
    "contains": "yv_bool(yv_tag($0)==Y_STR?ys_index_of($0,$1)>=0:yv_l(cg_find($0,$1))>=0)",
    "index": "cg_find($0,$1)", "pop": "cg_pop($0)", "remove": "cg_remove($0,$1)",
    "peek": "yv_len($0)?ya_get($0,yv_len($0)-1):yv_none()",
    "some": "cg_iter($0,$1,1)", "all": "cg_iter($0,$1,2)", "map": "cg_iter($0,$1,3)",
    "filter": "cg_iter($0,$1,4)", "find": "cg_iter($0,$1,5)", "foreach": "cg_iter($0,$1,0)",
    "sort": "cg_sort($0,$1,0)", "sorted": "cg_sort($0,$1,1)", "reduce": "cg_reduce($0,$1,$2)",
    "split": "ys_split($0,$1)", "join": "ys_join($0,$1)", "trim": "ys_trim($0)", "strip": "ys_trim($0)",
    "trim_start": "cg_trim_start($0)", "lstrip": "cg_trim_start($0)",
    "trim_end": "cg_trim_end($0)", "rstrip": "cg_trim_end($0)",
    "lower": "cg_str_case($0,65,90,32)", "upper": "cg_str_case($0,97,122,-32)",
    "repeat": "cg_str_repeat($0,$1)", "count": "cg_matches($0,$1,NULL)", "replace": "cg_matches($0,$1,$2)",
    "starts_with": "yv_bool(ys_starts_with($0,$1))", "ends_with": "yv_bool(ys_ends_with($0,$1))",
    "index_of": "yv_long(ys_index_of($0,$1))", "last_index_of": "yv_long(ys_last_index_of($0,$1))"
};

const CG_DIRECT = {
    "io.succeeded": "yv_bool(yr_has($0,\"value\"))", "io.buffer": "ya_bytes_zero(yv_l($0))",
    "io.text_option": "cg_field($0,\"value\")", "io.bytes_option": "cg_field($0,\"value\")",
    "io.count_option": "cg_field($0,\"value\")", "io.strings_option": "cg_field($0,\"value\")",
    "env.get": "fs_getenv($0)", "env.entries": "cg_environ()", "env.cwd": "cg_cwd()",
    // The bootstrap can render diagnostics but leaves interactive raw input
    // to the native compiler. Non-interactive config commands work in both.
    "tui.is_tty": "yv_bool(isatty((int)yv_l($0)))", "tui.raw_mode": "yv_bool(0)",
    // No live terminal display in the C seed.
    "tui.size": "yr(2,\"rows\",yv_long(0),\"cols\",yv_long(0))",
    "fs.read_text": "cg_io_result(\"read\",read_file($0))", "fs.write_text": "cg_written(write_file($0,$1),$1)",
    "fs.make_dir": "cg_void_result(cg_io_status(\"make_dir\",yv_truth(fs_make_dir($0,yv_l($1)))))",
    "fs.make_dirs": "cg_void_result(cg_io_status(\"make_dir\",yv_truth(fs_make_dirs($0))))",
    "fs.is_dir": "($follow?fs_is_dir($0):yv_bool((fs_path_mode_itself($0) & 61440) == 16384))",
    "fs.exists": "yv_bool($follow?access($0->u.s.p,F_OK)==0:fs_path_mode_itself($0)>=0)",
    "fs.mode": "cg_mode($0,$follow)", "fs.is_file": "fs_is_file($0)",
    "fs.remove_dir": "cg_void_result(cg_io_status(\"remove_dir\",yv_truth(fs_remove_dir($0))))",
    "fs.remove_file": "cg_void_result(cg_io_status(\"remove_file\",remove_file($0)))",
    "fs.open": "cg_open($0,$1)", "fs.create_new": "cg_open($0,ys(\"x\"))",
    "fs.file_option": "cg_field($0,\"value\")", "fs.from_fd": "yr(1,\"fd\",$0)",
    "fs.rename": "cg_void_result(cg_io_status(\"rename\",yv_truth(fs_rename($0,$1))))",
    "fs.read_into": "yv_long(fs_read_into(yv_l(cg_field($0,\"fd\")),$1,yv_l($2),yv_l($3)))",
    "fs.seek": "cg_seek($0,$1,$2)", "fs.close": "cg_void_result(cg_close($0))",
    "fs.read": "cg_io_result(\"read\",fs_read_bytes($0))", "fs.list_dir": "cg_io_result(\"list_dir\",fs_list_dir($0))",
    "fs.read_all": "cg_io_result(\"read\",read_all_bytes(yv_l(cg_field($0,\"fd\"))))",
    "fs.write_all": "cg_written(write_data(yv_l(cg_field($0,\"fd\")),$1),$1)",
    "fs.write": "cg_written(write_bytes($0,$1,yv_l($2)),$1)", "wait_pid": "yv_long(wait_pid(yv_l($0)))",
    "len": "yv_long(yv_len($0))", "ord": "yv_long(ys_ord($0))", "argv": "argv_()",
    "exit": "(exit_(yv_l($0)),yv_none())", "unwrap": "yv_unwrap($0)", "some": "$0",
    "process.command": "yr(2,\"program\",$0,\"args\",$1)",
    "process.shell": "$0", "process.run": "cg_run_process($0)",
    "process.succeeded": "yv_bool(yr_has($0,\"value\") && yv_l(cg_field(cg_field($0,\"value\"),\"code\"))==0)",
    "is_some": "yv_bool(!yv_is_none($0))", "clock_us": "yv_long(clock_us())", "heap_used": "yv_long(heap_used())",
    "bytes": "bytes_of($0)", "from_bytes": "from_bytes($0)", "trim": "ys_trim($0)", "split": "ys_split($0,$1)",
    "join": "ys_join($0,$1)", "index_of": "yv_long(ys_index_of($0,$1))", "chr": "ys_chr(yv_l($0))",
    "push": "ya_push($0,$1)", "byte_at": "yv_long(ys_byte_at($0,yv_l($1)))", "byte_len": "yv_long(byte_len($0))",
    "last_index_of": "yv_long(ys_last_index_of($0,$1))", "is_none": "yv_bool(yv_is_none($0))",
    "opt$test": "yv_bool(!yv_is_none($0))", "opt$val": "yv_unwrap($0)",
    "region$": "$0", "region$auto": "$0", "heap$": "$0", "ptr_addr": "$0", "ptr_from": "$0"
};

def cg_expand(pattern: str, names: [str]) -> str {
    let out = pattern
    if "$follow" in out { out = out.replace("$follow", len(names) > 1 ? "yv_truth($1)" : "1") }
    for i in 0..len(names) { out = out.replace(f"${i}", names[i]) }
    if "$" in out { eprintln("bootstrap: missing argument for ", pattern); exit(1) }
    out
}
