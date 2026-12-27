# std.url — Take apart a URL

Use `std.url` for HTTP and HTTPS addresses. Use [std.path](std-path.md) for local filenames. A URL has a scheme and authority; a filesystem path does not. None of the examples in this chapter connects to a host.

## Parse a host and port

```y,runnable
import std.url;
match url.parse("https://example.org:8443/items") {
    { value: u } => println(u.host, " ", u.port),
    { error: e } => println(e.message)
}
```

```output
example.org 8443
```

The host is `example.org` and the port is 8443. Without an explicit port the scheme chooses the default. The Boolean `secure` records the choice of scheme; parsing does not perform a TLS handshake.

## Reject a malformed port

```y,runnable
import std.url;
match url.parse("https://example.org:70000/") {
    { error: e } => println(e.message),
    { value: _ } => println("unexpected success")
}
```

```output
invalid HTTP port
```

The parser accepts port numbers from 1 through 65535. A bad port is a syntax error. Retrying a connection will not fix it. Change the port to 443 before moving on.

## Pick the right representation

```y,runnable
import std.url;
if let { value: u } = url.parse("https://example.org/a?x=2") {
    println(u.authority())
    println(u.origin())
    println(u.format())
}
```

```output
example.org
https://example.org
https://example.org/a?x=2
```

The authority identifies the host and any nondefault port. The origin includes the scheme. The full address includes the request path and query. The module accepts a DNS name or IPv4 host, not arbitrary schemes or user credentials embedded in the URL.

## Find the request target

```y,runnable
import std.url;
if let { value: u } = url.parse("https://Example.ORG?q=blue#top") {
    println(u.host)
    println(u.path)
}
```

```output
example.org
/?q=blue
```

The host has been lowercased. The parser supplies a slash for the missing path and preserves the query after it. The fragment `#top` is for the client and is not part of a request target.

## Resolve a relative reference

```y,runnable
import std.url;
if let { value: base } = url.parse("https://example.org/books/y/index") {
    match base.resolve("../style.css") {
        { value: u } => println(u.format()),
        { error: e } => println(e.message)
    }
}
```

```output
https://example.org/books/style.css
```

The reference is relative to the containing directory. A leading slash starts at the origin root instead. Use this operation for redirects and session links rather than concatenating two strings.
