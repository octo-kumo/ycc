// The C seed needs only these roots and their transitive Y definitions.
// The manifest hashes the same modules the generator can link.
const CG_LIBS: { str => [str] } = {
    "crypto": ["sha256", "hex"],
    "path": ["dirname", "join", "basename"],
    "json": ["escape", "parse", "stringify", "obj", "object", "array", "as_arr", "as_long",
        "as_obj", "as_str", "boolean", "field", "get_str", "is_null", "nul", "num", "str"]
};
export { CG_LIBS };
