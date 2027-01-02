// expect-error: gpu_surface expects a named shader function
// expect-error: gpu_sky expects a function, got str
// expect-error: gpu_cloud expects the literal "compact" as its second argument
// expect-error: gpu_sky expects the literal "compact" as its second argument
let text = "not a shader"
let sky = gpu_sky(text)
let source = gpu_surface("not a function")
let code = gpu_cloud(text, "pack")
let dynamic = gpu_sky(text, text)
