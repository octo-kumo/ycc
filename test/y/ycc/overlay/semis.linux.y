type Settings = { value: long, bias: long }
let cfg: Settings = { value: 1, bias: 1 }
def current() -> { value: long } {
    { value: cfg.value + cfg.bias }
}
