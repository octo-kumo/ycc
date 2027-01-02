// XDND text/uri-list parsing: local file URIs only, percent-decoded.
import uri from "../std/ui/ui_uri.y";

test local_paths {
    let text = "# first\r\n\r\nfile:///tmp/plain.txt\r\nfile:///tmp/two%20words.txt\nfile://localhost/var/x\nfile:/tmp/minimal\n";
    let paths = uri.parse_list(text);
    assert paths == ["/tmp/plain.txt", "/tmp/two words.txt", "/var/x", "/tmp/minimal"]
}

test percent_and_utf8 {
    assert uri.parse_list("file:///tmp/caf%C3%A9%20au%20lait") == ["/tmp/café au lait"]
    assert uri.parse_list("file:///tmp/%2Fslash") == ["/tmp//slash"]
    assert uri.parse_list("file:///") == ["/"]
}

test rejects_other_sources {
    let text = "https://example.com/a\nfile://server/share\nfile://\nrelative/path\nfile:///tmp/%ZZ\nfile:///tmp/%00\n#file:///tmp/comment\n";
    assert uri.parse_list(text) == []
}

test trims_and_case {
    assert uri.parse_list("  file://LOCALHOST/tmp/a  \n") == ["/tmp/a"]
    assert uri.parse_list("FILE:///tmp/upper\n") == ["/tmp/upper"]
    assert uri.parse_list("") == []
}
