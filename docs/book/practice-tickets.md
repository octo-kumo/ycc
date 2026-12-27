# Practice: Print a Ticket Total

A small theatre sells tickets for 305 cents. A group buying at least four pays 275 cents per ticket instead. The box office needs a line such as `Total: 6.10`. Write the arithmetic first. Leave the punctuation for later.

Each listing is a complete program. Before looking at the next one, try making the change in your own copy.

## Work in one unit

How many cents do two regular tickets cost?

```y,runnable
let count = 2
let cents = count * 305
println(cents)
```

```output
610
```

There is no decimal approximation to worry about when the inputs and the output are all whole cents. The name `cents` is a reminder: the printer still needs to turn that number into a price.

## Select a rate at the boundary

Test the rate separately. What should happen with **exactly** four people?

```y,runnable
let count = 4
let rate = if count >= 4 { 275 } else { 305 }
println(rate)
```

```output
275
```

Now change 4 on the first line to 3. The result should be 305. This pair of tests distinguishes `>=` from `>`. The discount applies to **all** the tickets, not just the fourth one.

## Split whole units from change

Take a price we already know. Divide by 100 to count complete groups of 100 cents.

```y,runnable
let cents = 305
println(cents / 100)
println(cents % 100)
```

```output
3
5
```

Both operands are integers. The first operation keeps the quotient and the second the remainder. Reconstruct the price: three hundreds and five more make 305. A price of 300 would leave a remainder of zero.

## Keep two digits on the right

```y,runnable
let change = 5
println(f"{change:02d}")
```

```output
05
```

A bare `5` after the point would mean fifty cents. The width and leading zero ensure two digits even when the remainder is a single digit. Try 0 and 75 as well.

## Print a small price list

Now combine the pieces you have tested. The loop prints totals for one through five people. Why does it end at 6?

```y,runnable
for count in 1..6 {
    let rate = if count >= 4 { 275 } else { 305 }
    let cents = count * rate
    let whole = cents / 100
    let change = cents % 100
    println(f"{count} tickets: {whole}.{change:02d}")
}
```

```output
1 tickets: 3.05
2 tickets: 6.10
3 tickets: 9.15
4 tickets: 11.00
5 tickets: 13.75
```

The high end of the range is excluded. Check the fourth row by hand: four times 275 gives 1100 cents, not the regular price of 1220.

The arithmetic is right, but the first label is awkward. Can you fix just the label while leaving the price calculation alone?

## Check your change

```y,runnable
for count in 1..3 {
    let label = if count == 1 { "ticket" } else { "tickets" }
    println(f"{count} {label}")
}
```

```output
1 ticket
2 tickets
```

Move the `label` binding into your price-list loop and replace the word `tickets` in its format string with `{label}`. Only the first line should change.

**Next experiment.** The group rate now starts at five tickets. Predict which of the five totals will change, then rerun the price list. Check that the display still pads a zero remainder correctly.
