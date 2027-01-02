// Static glTF 2.0, with no graphics device or world required.
import std.scene;
import std.fs;
import std.path as paths;
import syntax from "./syntax.y";
import buffers from "./buffers.y";
import meshes from "./meshes.y";
import hierarchy from "./hierarchy.y";

export { Error, load, decode };

/** Decode one embedded glTF or GLB. No file access, including relative URIs. */
def decode(bytes: [byte]) -> Result<scene.Model, Error> {
    import_model(bytes, none)
}

/** Load a local model. External .bin buffers are restricted to relative
paths below the model directory, without symlinks (Linux with procfs). */
def load(path: str) -> Result<scene.Model, Error> {
    let bytes = try fs.read(path, MAX_FILE) catch e => { fail file_error(path, e) }
    import_model(bytes, some(paths.dirname(path)))
}
