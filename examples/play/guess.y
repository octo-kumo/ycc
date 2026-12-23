// Waits for you to type. The program really is asleep in readline(), and
// wakes up where it stopped.
import std.random;

let secret = random.range(random.seeded(time_us()), 1, 100);
let tries = 0;
println("I picked a number from 1 to 100.")

while true {
    print("Your guess: ")
    let line = readline();
    if line == none { break }
    let guess = line! to long;
    if guess == none { println("A number, please."); continue }
    tries++
    if guess! < secret { println("Higher.") }
    else if guess! > secret { println("Lower.") }
    else { println(f"Yes, {secret}. That took {tries} tries."); break }
}
