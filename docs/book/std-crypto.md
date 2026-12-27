# std.crypto — Work with digests and bytes

This low-level module works with byte arrays. For a secure client connection, use [std.tls](std-tls.md) or [std.http](std-http.md) rather than assembling a protocol from individual operations.

## Display bytes as hexadecimal

```y,runnable
import std.crypto;
let data = b"\x00\x10\xff"
println(crypto.hex(data))
```

```output
0010ff
```

The six characters `0010ff` represent three bytes. A leading zero is part of the representation. Use `unhex` to get bytes back when the source is known to have the expected format. Do not compare displayed hexadecimal text with raw bytes.

## Read a known byte string

```y,runnable
import std.crypto;
let data = crypto.unhex("0041ff")
println(data.length)
println(data[1] as long)
```

```output
3
65
```

The first byte is zero. It did not terminate the array. The second byte has hexadecimal spelling `41`, or 65 in decimal. Here the input is a known literal. For a field in a file, check the format and length required by that file rather than just assuming an array returned by `unhex` has the expected size.

## Agree on the byte order

```y,runnable
import std.crypto;
let tag = 0x1234
println(crypto.hex(crypto.be_bytes(tag, 2)))
println(crypto.hex(crypto.le_bytes(tag, 2)))
```

```output
1234
3412
```

Both calls start with the same integer. The width argument is in bytes. The first call puts the more significant byte first and the second puts it last. The two arrays would be different inputs to the next operation. For ordinary file formats, use [std.struct](std-struct.md).

## Compute a digest

```y,runnable
import std.crypto;
let digest = crypto.sha256(b"abc")
println(digest.length)
```

```output
32
```

The result has 32 bytes. A final newline in the input would be another byte and change the digest. When comparing a file with an expected digest, read the file as bytes rather than splitting and rejoining its lines. A digest alone does not establish who supplied the data.

## Pass a digest function to another operation

```y,runnable
import std.crypto;
let algorithm = crypto.hash_sha256()
let data = b"example"
let digest = crypto.hash_digest(algorithm, data)
println(crypto.bytes_eq(digest, crypto.sha256(data)))
```

```output
true
```

The first line after the import selects an algorithm. It does not read the data. `hash_digest` applies that choice to a particular byte array. `bytes_eq` compares contents. Two independently allocated arrays can contain the same bytes.

Try `hash_sha384()` with `sha384(data)` as the second expression. A `Hash` describes an algorithm. Its `size` field counts bytes in the result; its `block` field counts bytes per processing block. These are different quantities.

## Measure the result

```y,runnable
import std.crypto;
let data = b"example"
println(crypto.sha256(data).length)
println(crypto.sha384(data).length)
println(crypto.sha512(data).length)
```

```output
32
48
64
```

The algorithm names count **bits**. The arrays count **bytes**. The hexadecimal representation has **two characters per byte**. Which of the three results would occupy 96 characters in a text field?

## Read a call that also takes a key

This example uses a public test string. It shows the shapes of the inputs and the size of the output. It does not establish a shared secret.

```y,runnable
import std.crypto;
let algorithm = crypto.hash_sha384()
let tag = crypto.hmac(algorithm, b"sample", b"hello")
println(tag.length)
```

```output
48
```

The second argument is the key input and the third is the message. They have the same Y type but are not interchangeable. Unlike `hash_digest` this operation has two byte-array inputs. In the related derivation interface, `hkdf_extract` takes a salt and input material, while `hkdf_expand` takes a previous result, a context and an output length. These are different roles, not additional message fields.

## Request operating-system randomness

This example runs locally and prints only the byte count.

```y,native
import std.crypto;
match crypto.random_bytes(16) {
    { value: data } => println(data.length),
    { error: e } => eprintln(e.message, ": ", e.code)
}
```

Handle failure as a real error. The repeatable stream in [std.random](std-random.md) serves a different purpose. Avoid logging private random material. The low-level module does not promise constant-time behavior; do not infer such a guarantee from the function names.

## Follow a matched pair

Test one seal and one open in the same process. The local example requests fresh inputs for this single exchange. It prints only the recovered sample text. No files, network connections or stored keys are involved.

```y,native
import std.crypto;
def round_trip() -> Result<[byte], crypto.Error> {
    let key = try crypto.random_bytes(32)
    let nonce = try crypto.random_bytes(12)
    let label = b"sample"
    let sealed = try crypto.chacha_seal(key, nonce, label, b"hello")
    crypto.chacha_open(key, nonce, label, sealed)
}
match round_trip() {
    { value: data } => println(from_bytes(data)),
    { error: e } => eprintln(e.message)
}
```

```output
hello
```

The label is the associated data. It is supplied separately to both calls, not returned as part of `hello`. Only a successful open provides a byte array. Handle an error as a failure; the module distinguishes `INVALID` from `AUTH_FAILED`. The paired `gcm_seal` and `gcm_open` functions have the same argument roles. The example checks a library interface, not a complete protocol.

## Read the lower-level declarations

The module also exposes operations used by other library code. Read the caller to see which representation it supplies:

- `chacha20` and `poly1305` are individual operations, not synonyms for the matched pair above. `aes_key` prepares an `AesKey` for `aes_encrypt`, which accepts one block.
- `x25519_base` takes one byte array. `x25519` takes a second array representing the peer input. Both are fallible. They do not carry a hostname or a certificate.
- `rsa_verify_pkcs1` and `rsa_verify_pss` check signatures; the latter takes an explicit `Hash`. `rsa_sign_pkcs1` is a different operation with a different input contract.
- `p256` and `p384` supply curve descriptions for `ecdsa_verify`. These verification functions take separate numeric components as arrays, not a PEM string. For certificate objects and chain checks see [std.x509](std-x509.md).

For an application using an existing network protocol, start with that protocol's client library. An individual verification result is not the result of a complete connection attempt.

## Compare content across representations

Look for `sha256(im.px)` in [the paint program](../../examples/paint/paint.y). That check concerns the pixels **after decoding**. It is not a digest of the original compressed file. Two different compressed representations of the same pixels can pass the same image test.
