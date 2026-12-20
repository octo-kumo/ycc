def api() -> long { 8 }
def hidden() -> long { 9 }
export {
    /* the following are private
       hidden, } */
    api // keep this one
}; // trailing comment
