# Practice: Build a Reading List

You have a shelf of books and time for one short book. Choose unread books of at most 200 pages. Put the shortest first, keeping the order on the shelf when lengths match. Do not rearrange the shelf.

This is a good test of the difference between a new **array** and new **elements**. Each step uses a small enough input to inspect by hand.

## Describe one item

```y,runnable
type Book = { title: str, pages: long, read: bool }
let item: Book = { title: "Orchards", pages: 150, read: false }
println(item.title)
```

```output
Orchards
```

A book has one title, one page count and one reading status. All three belong together. Three separate arrays would have to be kept in sync every time a book moved.

## Decide whether a book belongs

```y,runnable
type Book = { title: str, pages: long, read: bool }
def eligible(b: Book) -> bool { !b.read && b.pages <= 200 }

let item: Book = { title: "Rain", pages: 200, read: false }
println(eligible(item))
item.read = true
println(eligible(item))
```

```output
true
false
```

The book at exactly 200 pages is short enough. The second call sees a different status on the same book. Try a 201-page unread book before using the rule on a collection.

## Check the comparison separately

```y,runnable
def shorter(a: long, b: long) -> long {
    if a < b { -1 } else if a > b { 1 } else { 0 }
}
let lengths = [150, 200, 90, 150]
println(lengths.sorted(shorter))
println(lengths)
```

```output
[90, 150, 150, 200]
[150, 200, 90, 150]
```

The comparison is negative if the first number should come first and zero on a tie. The second line verifies that `sorted` returned a new array. Had we used `sort`, this test would show a rearranged input.

## Make a selection

Now we can use the rule as a callback. Compare the pages of the two books rather than asking Y to compare whole records. Predict which two titles will tie.

```y,runnable
type Book = { title: str, pages: long, read: bool }
def eligible(b: Book) -> bool { !b.read && b.pages <= 200 }
def shorter(a: long, b: long) -> long {
    if a < b { -1 } else if a > b { 1 } else { 0 }
}

let shelf: [Book] = [
    { title: "Orchards", pages: 150, read: false },
    { title: "Harbor", pages: 90, read: true },
    { title: "Rain", pages: 150, read: false },
    { title: "Birds", pages: 80, read: false },
    { title: "Maps", pages: 230, read: false }
]
let choices = shelf.filter(eligible)
let order = choices.sorted((a, b) => shorter(a.pages, b.pages))
for book in order { println(book.title) }
```

```output
Birds
Orchards
Rain
```

Harbor failed the first part of the rule. Maps failed the second. Orchards and Rain have equal lengths, so the stable sort kept their original order. Try changing only the page count of Maps to 150.

## Mark the chosen book as read

```y,runnable
type Book = { title: str, pages: long, read: bool }
let shelf: [Book] = [
    { title: "Birds", pages: 80, read: false }
]
let choices = shelf.filter(b => !b.read)
if choices.length > 0 { choices[0].read = true }
println(shelf[0].read)
println(choices.length)
```

```output
true
1
```

The selection is a new array, but it contains the very same book. Updating the record through the list is visible on the shelf. The list did not remove the book in response: `filter` ran once. Run the filter again to build an up-to-date list.

**Try it.** Return to the full selection. Mark its first choice as read and repeat the selection. The first title should now be Orchards. Keep the length check: if all books have been read, position zero is invalid.
