type Settings = { value: long }
let cfg: Settings = { value: 1 }
def current() -> { value: long } {
    { value: cfg.value }
}
let offset = if (current().value == 2) { 40 } else { 0 }
println(current().value + offset);
