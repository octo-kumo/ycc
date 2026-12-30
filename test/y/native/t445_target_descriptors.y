import config from "../../../src/y/target.y";

println(config.target_arch_name(), " ", config.target_word());
foreach (name in ["linux", "win", "kernel", "web", "macos"]) {
    let info = config.target_info(name);
    println(info.name, " ", info.format, " ", info.threads);
    println(info.runtime);
    println(info.sysregs, " ", info.stack_room, " ", info.stack_base);
};
println(config.target_known("linux"), " ", config.target_known("other"));
println(config.target_names());
res_target = "win";
println(config.target_os(), " ", config.target_is_windows(), " ", config.target_is_kernel());
res_target = "kernel";
println(config.target_os(), " ", config.target_is_windows(), " ", config.target_is_kernel());
