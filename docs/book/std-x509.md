# std.x509 — Read certificates

Certificates have several representations. A PEM bundle is text containing one or more encoded certificates. DER is the binary representation of one certificate. Parsing and establishing trust are separate operations.

## Extract certificates from a bundle

```y,runnable
import std.x509;
let entries = x509.pem_certs("no certificate here")
println(entries.length)
```

```output
0
```

An empty list means there was no certificate to parse. Each returned entry is still a byte array. `anchors_pem` instead constructs certificate objects for an explicitly supplied trust set.

## Report a parse error

```y,runnable
import std.x509;
match x509.parse_cert(b"not a certificate") {
    { value: _ } => println("parsed"),
    { error: e } => println(e.message)
}
```

```output
malformed certificate
```

A syntactically readable certificate is not necessarily valid for a particular host, time or purpose. Do not treat the success branch as approval to use it.

## Compare a host pattern

```y,runnable
import std.x509;
println(x509.name_matches("*.example.org", "docs.example.org"))
println(x509.name_matches("*.example.org", "a.b.example.org"))
```

```output
true
false
```

The wildcard covers one label, not two. `cert.names_host(host)` uses the certificate's names. A pattern match alone says nothing about the issuer.

## Read the names from a local certificate

Save the **public** certificate for your own test service in `service.pem`. This example reads it from the current directory without connecting to a service. It expects the leaf first and checks only the name `localhost`.

```y,check
import std.fs;
import std.x509;
match fs.read_text("service.pem", 65536) {
    { error: e } => eprintln(e.operation, ": ", e.code),
    { value: pem } => {
        let chain = x509.pem_certs(pem)
        if chain.length == 0 {
            eprintln("no certificate")
        } else {
            match x509.parse_cert(chain[0]) {
                { value: cert } => println(cert.names_host("localhost")),
                { error: e } => eprintln(e.message)
            }
        }
    }
}
```

Compare the branches. A missing file is an I/O problem. A file with no certificate entries has no first item to parse. A parsed leaf can give either `true` or `false` for the name. Even `true` is not a chain check.

## Inspect an explicit set of anchors

```y,check
import std.fs;
import std.x509;
match fs.read_text("roots.pem", 1048576) {
    { value: pem } => println(x509.anchors_pem(pem).length),
    { error: e } => eprintln(e.operation, ": ", e.code)
}
```

Supply a public PEM bundle from your test environment. This count includes only certificates the parser accepted. It is not a count of lines or a guarantee that every entry was readable. The trust set is an **input to** verification; it must come from the application configuration, not from the chain being checked.

## Understand a chain check

`verify_chain` takes an array of DER byte arrays, leaf first, the expected hostname and a time in seconds. Convert the epoch clock with `time_us() / 1000000`. The return is `Result<void, x509.Error>`: `Ok<void>` means the checks passed. `verify_chain_with` takes an explicit set of trusted anchors.

The implementation checks a path to a trust anchor, names, validity intervals, signatures and supported constraints. It does not implement revocation or certificate policy processing. For a normal client, let [std.tls](std-tls.md) perform the handshake and certificate checks together.

## Reject a missing chain

```y,runnable
import std.x509;
let chain: [[byte]] = []
let roots: [x509.Cert] = []
if let { error: e } = x509.verify_chain_with(chain, "example.org", 0, roots) {
    println(e.message)
}
```

```output
no certificate
```

There is no leaf to examine, so the check stops before it could use the time or any root. Zero is a fixed test input, **not** a way to ask for the current time. Supply the actual time to a real check.

`system_roots()` reads the host's trust set. Its contents depend on the host. `verify_signed` answers a narrower question about signed data given a leaf certificate and signature scheme. It does not replace verifying the chain or checking the peer name.

## Verify the saved chain

Use the two public files from the earlier steps. This time `service.pem` must include any intermediate certificates needed to connect the leaf to a root in the independently configured `roots.pem`. Assume your local service is called `localhost`. No network connection is made.

```y,check
import std.fs;
import std.x509;
let { value: service } = fs.read_text("service.pem", 1048576) else {
    eprintln("cannot read service.pem")
    exit(1)
}
let { value: trust } = fs.read_text("roots.pem", 1048576) else {
    eprintln("cannot read roots.pem")
    exit(1)
}
let chain = x509.pem_certs(service)
let roots = x509.anchors_pem(trust)
let now = time_us() / 1000000
if let { error: e } = x509.verify_chain_with(chain, "localhost", now, roots) {
    eprintln(e.message)
    exit(1)
}
println("verified")
```

On success the word `verified` refers to this **saved chain** for this name, time and set of roots. It does not mean that a live server has presented the certificate or proved possession of its key. Compare the inputs with the earlier name-only check. If your service has a certificate for `localhost` alone, change only the requested name to `other.example`. The same files now fail the name check. Restore the name before using the program again.
