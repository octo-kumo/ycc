// Welcome to Y. Press Run, then open a stage below the output
// to see what the compiler made of this program.

type Planet = { name: str, km: long };

let planets: [Planet] = [
    { name: "Mercury", km: 4879 },
    { name: "Earth", km: 12742 },
    { name: "Jupiter", km: 139820 },
];

def bar(n: long) -> str { join(range(n).map(_ => "#"), "") }

for p in planets {
    println(f"{p.name:<8} {p.km:>7} km  {bar(p.km / 4000)}")
}

let biggest = planets.reduce((a, b) => a.km > b.km ? a : b, planets[0]);
println(f"\n{biggest.name} is {biggest.km / planets[1].km} times as wide as Earth.")
