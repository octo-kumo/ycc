// The C seed needs only these roots and their transitive Y definitions.
// The manifest hashes the same modules the generator can link.
const CG_LIBS: { str => [str] } = {
    "crypto": ["sha256", "hex"],
    "path": ["dirname", "join", "basename"],
    "struct": ["be16", "be32", "get_i16be", "u16be", "put_be32", "zeros", "le16", "le32", "u32le"],
    "zlib": ["crc32"],
    "json": ["escape", "parse", "stringify", "obj", "object", "array", "as_arr", "as_long",
        "as_obj", "as_str", "boolean", "field", "get_str", "is_null", "nul", "num", "str"]
};
export { CG_LIBS };
