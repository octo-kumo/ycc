let s: [str] = [];
println(s.pop(), " ", s.shift(), " ", s.deq(), " ", s.peek());
for i in 0..5 {
    s.enq("v" + i as str);
    if len(s) > 2 { s.deq(); };
};
println(s, " peek=", s.peek()!, " has=", is_some(s.peek()));
println("pop=", s.pop()!, " left=", s);
let q: [long] = [0];
let before = heap_used();
let sum = 0;
for i in 0..100000 { q.push(i); sum += q.shift()!; };
println(heap_used() - before < 200, " ", sum);
