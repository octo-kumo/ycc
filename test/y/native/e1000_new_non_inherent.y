// expect-error: must be declared in the same module
import module_access;
def new module_access.Disk(n: long) { { number: n } }
