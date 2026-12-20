// expect-error: unexpected code after export
def api() { 1 }
export {
    api
}; print(api());
