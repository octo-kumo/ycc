// expect-error: WorkItem cannot escape; use its methods directly in the compute kernel
// expect-error: WorkItem must be the first parameter of a top-level compute kernel
// expect-error: WorkItem has no method 'dispatch'
def escape(w: WorkItem) compute -> void {
    let saved = w
    let closure = () => w.global_x()
}
def wrong(n: long, w: WorkItem) compute -> void {}
def host(w: WorkItem) -> void {}
def submit(w: WorkItem) compute -> void { w.dispatch() }
