// expect-error: shared_f32 takes 1 constant integer size
def k(work: WorkItem) compute -> void {
    let _ = work.shared_f32();
}
