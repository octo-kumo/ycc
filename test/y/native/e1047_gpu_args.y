// expect-error: global_x takes no arguments
// expect-error: barrier takes no arguments
def k(work: WorkItem) compute -> void {
    let _ = work.global_x(1)
    work.barrier(2)
}
