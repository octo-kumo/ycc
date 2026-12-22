// ycc run --gc=auto examples/generic_queue.y
// The comparator is called through a record field, so use the collector.
import collections;

type Task = { name: str, priority: long };

def next<T>(queue: collections.Heap<T>) -> Result<T, str> {
    let item = collections.heap_pop<T>(queue);
    if (item == none) { return { error: "queue is empty" }; };
    { value: item! }
};

let queue = collections.heap_new<Task>(def (a: Task, b: Task) -> bool { a.priority > b.priority });
collections.heap_push<Task>(queue, { name: "background", priority: 1 });
collections.heap_push<Task>(queue, { name: "urgent", priority: 9 });
while (true) {
    match next<Task>(queue) {
        Ok<Task> task => println(task.value.name),
        Err<str> e => { println(e.error); break; }
    };
};
