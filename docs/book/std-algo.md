# std.algo — Search sequences and graphs

Algorithms have preconditions. A binary search assumes order. A graph search assumes every neighbor is a valid vertex. Decide how to represent the input before choosing a function.

## Count equal entries in sorted data

```y,runnable
import std.algo;
let xs = [1, 3, 3, 3, 7]
let start = algo.lower_bound(xs, 3)
let stop = algo.upper_bound(xs, 3)
println(stop - start)
```

```output
3
```

`start` is the first index with value at least 3. `stop` is the first strictly greater one. Their difference is three. Either boundary can equal the array length; do not index it without checking. `bsearch` instead gives the first exact match or -1.

## Look for a particular value

```y,runnable
import std.algo;
let sizes = [8, 10, 10, 12]
println(algo.bsearch(sizes, 10))
println(algo.bsearch(sizes, 11))
```

```output
1
-1
```

There are two tens. The first is at index one. There is an insertion position for 11, but **no match**. Check for the negative answer before using the result as an index. If the question was “which size is at least 11?”, use the lower bound instead.

## Insert a name in a sorted list

```y,runnable
import std.algo;
let names = ["Amy", "Lee", "Sam"]
let at = algo.lower_bound_str(names, "Pat")
names.insert(at, "Pat")
println(names)
```

```output
[Amy, Lee, Pat, Sam]
```

The search returns the position of `Sam`. Insertion moves `Sam` right. Replace `Pat` with `Zoe` in both places. The returned position is now the old length, a valid insertion point but not a valid position to read. Use the same byte order to sort and search.

## List small prime numbers

```y,runnable
import std.algo;
println(algo.primes(13))
println(algo.is_prime(1))
```

```output
[2, 3, 5, 7, 11, 13]
false
```

The upper bound is included. A list is useful when you need all the numbers up to a modest limit. For one number use the predicate, which avoids constructing that list. `factorize` has a different result shape: a list of factors in ascending order with repeats, not a list of distinct numbers up to a limit.

## Search an implicit sequence

```y,runnable
import std.algo;
let cut = algo.partition_point(10, i => i * i >= 20)
println(cut)
```

```output
5
```

For indices zero through four the predicate is false. From five onward it is true. This single transition is the essential requirement. No array of squares is needed. If it never becomes true the result is 10, just past the last index. For the same kind of boundary in sorted text use `lower_bound_str`.

## Collapse adjacent repeats

```y,runnable
import std.algo;
println(algo.dedup([1, 1, 2, 1]))
```

```output
[1, 2, 1]
```

The final 1 remains because it is in a new run. Sort first to obtain one item per distinct value, or use a set when order should not select the result.

## Answer repeated range sums

```y,runnable
import std.algo;
let prefix = algo.prefix_sums([4, 7, 2, 9])
println(prefix[3] - prefix[1])
```

```output
9
```

Entry zero is zero. Entry three includes 4, 7 and 2. Removing the prefix through entry one leaves 7 plus 2. After building the prefix array, each half-open range sum takes two reads and a subtraction.

## Change the starting position

```y,runnable
import std.algo;
let days = [1, 2, 3, 4]
println(algo.rotate(days, 1))
println(days)
```

```output
[2, 3, 4, 1]
[1, 2, 3, 4]
```

A positive count rotates left. The first item moves to the end and the input stays unchanged. Use a negative count to move in the other direction.

## Select one rank

```y,runnable
import std.algo;
let times = [9, 2, 5]
println(algo.kth_smallest(times, 1))
```

```output
5
```

Ranks start at zero, so the requested item is the middle one, 5. The operation uses a copy; the original order still represents the order of observations. An out-of-range rank gives `none`. When you need many ranks from the same data, consider sorting one copy instead.

## Skip values without reordering

```y,runnable
import std.algo;
println(algo.lis([3, 1, 2, 2, 4]))
```

```output
3
```

A longest strictly increasing subsequence is 1, 2, 4. Its length is three, which is the returned value. The second 2 cannot extend it because equal is not strictly greater. A subsequence can omit positions; a slice cannot skip over its middle.

## Search for overlapping text

```y,runnable
import std.algo;
println(algo.kmp("banana", "ana"))
```

```output
[1, 3]
```

Matches start at byte positions 1 and 3. To measure how many edits separate two strings instead, use `edit_distance`. `lcs` looks for a common subsequence; the matching characters do not have to be consecutive.

## Compare two spellings

```y,runnable
import std.algo;
println(algo.edit_distance("notes", "note"))
```

```output
1
```

Removing the final byte takes one edit. Insertion and substitution also cost one each. This calculation counts bytes, not Unicode characters. It is a measure of distance, not the sequence of edits to perform.

## Read what stayed in order

```y,runnable
import std.algo;
println(algo.lcs("cart", "coat"))
```

```output
cat
```

A longest common **subsequence** need not be adjacent. Skip the `r` in the first word and the `o` in the second. This is not a substring search. There can be more than one longest answer. Use byte-oriented examples like these when explaining the positions; byte algorithms need not preserve whole Unicode characters.

## Locate repeated prefixes

```y,runnable
import std.algo;
println(algo.z_function("ababa"))
```

```output
[5, 0, 3, 0, 1]
```

At each offset the result counts the bytes that agree with the start of the same string. At offset two, `aba` matches the first three bytes. At offset one the first byte already differs. The whole result is `[5, 0, 3, 0, 1]`.

## Count selections

```y,runnable
import std.algo;
println(algo.choose(5, 2) ?? -1)
```

```output
10
```

There are ten ways to choose a pair from five. Invalid arguments or a result too large for a long give `none`. Avoid materializing `combinations` or `permutations` just to count them: the number of results can grow much faster than the input.

## See the selections themselves

```y,runnable
import std.algo;
let entries = [1, 2, 3]
println(algo.combinations(entries, 2))
```

```output
[[1, 2], [1, 3], [2, 3]]
```

The pair `[2, 1]` is not a fourth selection. It would pick the same two positions as `[1, 2]`. The outer array stores all the selections at once. For a count alone, do not build this array.

## Count order as part of the answer

```y,runnable
import std.algo;
let pair = [1, 2]
println(algo.permutations(pair))
```

```output
[[1, 2], [2, 1]]
```

This time the two orders are distinct. Each answer uses every input position. With three distinct inputs there are six orders, then 24 for four, then 120 for five. Keep the input small when collecting every answer.

## Visit one ordering at a time

```y,runnable
import std.algo;
let order = [1, 1, 2]
println(order)
while algo.next_permutation(order) {
    println(order)
}
```

```output
[1, 1, 2]
[1, 2, 1]
[2, 1, 1]
```

Starting in sorted order visits each distinct ordering. The function rearranges the array itself. After the last ordering it restores ascending order and returns false. Save a slice if you need to keep one arrangement. The materializing `permutations` function instead treats equal positions as distinct; use it only for very small inputs.

## Fit a capacity

```y,runnable
import std.algo;
let weights = [2, 3, 4]
let values = [3, 4, 5]
println(algo.knapsack(weights, values, 5))
```

```output
7
```

The first two items fit together and give value 7. The heavier third item alone gives only 5. Each item is available at most once. This returns the best **value**, not the indices. Pair the arrays by position and use nonnegative weights and capacity. A large capacity increases the cost even for a short list.

## Count edges from a starting point

```y,runnable
import std.algo;
let links: [[long]] = [[1, 2], [3], [], [], []]
println(algo.bfs(links, 0))
```

```output
[0, 1, 1, 2, -1]
```

Row zero lists edges from vertex zero to vertices one and two. Vertex three takes two edges via one. Vertex four is isolated. The distances are `[0, 1, 1, 2, -1]`. To model an undirected connection, put an edge in both rows.

## Follow one branch before coming back

```y,runnable
import std.algo;
let next: [[long]] = [[1, 2], [3], [], [], []]
println(algo.dfs(next, 0))
```

```output
[0, 1, 3, 2]
```

Vertex 0 leads to 1 and 2. A depth-first search takes 1 and follows its edge to 3 before returning to 2. Vertex 4 is not reachable from 0, so it never appears. These are vertex numbers **in visit order**, not distances indexed by vertex. Reverse the two neighbors of 0 and predict the new order.

## Charge a cost per edge

```y,runnable
import std.algo;
let links: [[long]] = [[1, 2], [2], []]
let costs: [[long]] = [[2, 9], [3], []]
println(algo.dijkstra(links, costs, 0))
```

```output
[0, 2, 5]
```

Keep weights parallel to neighbors, in the same order. Each must be nonnegative. The route through one costs 5, less than the direct cost 9. Use `shortest_path` for the vertices of a path rather than the distance table.

## Recover the route

```y,runnable
import std.algo;
let links: [[long]] = [[1, 2], [2], []]
let costs: [[long]] = [[2, 9], [3], []]
println(algo.shortest_path(links, costs, 0, 2))
```

```output
[0, 1, 2]
```

Compare this with the distance table. The answer is now `[0, 1, 2]`: the starting vertex, the intermediate vertex, then the destination. An unreachable destination gives an empty array. `dfs` instead produces a depth-first visit order, which need not be a shortest route.

## Label connected groups

```y,runnable
import std.algo;
let links: [[long]] = [[1], [], [3], []]
println(algo.components(links))
```

```output
[0, 0, 1, 1]
```

The component labels are `[0, 0, 1, 1]`. For this question the edges are treated as undirected. A shared label does not prove that a directed path exists in both directions.

## Connect a network at minimum total cost

```y,runnable
import std.algo;
let edges = [[0, 1, 3], [1, 2, 2], [0, 2, 9]]
println(algo.kruskal(3, edges))
```

```output
[[1, 2, 2], [0, 1, 3]]
```

This input is an edge list, **not** an adjacency list. Each row gives the two endpoints and the weight. The two cheaper links connect all three vertices, so the link of cost 9 is unnecessary. Disconnected input yields a forest, with one tree per component. This is not the same question as finding the cheapest route between two selected vertices.

## Detect a dependency cycle

```y,runnable
import std.algo;
let edges = [[1], [0]]
println(algo.toposort(edges) == none)
```

```output
true
```

Each vertex has to precede the other. No linear order satisfies both. For an acyclic graph there may be several valid orders; test the dependency constraints rather than a single incidental order.
