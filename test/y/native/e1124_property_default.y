// expect-error: property parameters cannot have defaults
type Thermometer = { reading: long }
def (t: Thermometer) set temperature(v: long = 20) -> void { t.reading = v; }
