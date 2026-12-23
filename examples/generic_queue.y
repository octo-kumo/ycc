// ycc run --gc=auto examples/generic_queue.y
// The comparator is called through a record field, so use the collector.
import collections;

type Task = { name: str, priority: long };

def next<T>(queue: collections.Heap<T>) -> Result<T, str> {
    let item = queue.pop();
    if (item == none) { return { error: "queue is empty" }; };
    { value: item! }
};

let queue = new collections.Heap<Task>(def (a: Task, b: Task) -> bool { a.priority > b.priority });
queue.push({ name: "background", priority: 1 });
queue.push({ name: "urgent", priority: 9 });
while (true) {
    match next<Task>(queue) {
        Ok<Task> task => println(task.value.name),
        Err<str> e => { println(e.error); break; }
    };
};
