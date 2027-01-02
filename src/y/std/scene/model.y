import std.spatial as s;

/** A source node in parent-before-child order. `source` is its file index;
`parent` indexes Model.parts, or -1 for roots. Meshes are shared primitives. */
type ModelPart = { source: long, name: str, parent: long, local: s.TRS, meshes: [Mesh] }

/** Reusable, read-only hierarchy. Materials are in source order, excluding
implicit defaults. Editing a shared material affects all placements. */
type Model = { parts: [ModelPart], materials: [Material] }

/** One placement. The extra group `node` moves the whole model. `nodes`
corresponds to model.parts; `meshes` follows part order then primitive order. */
type ModelNode = { node: Node, model: Model, nodes: [Node], meshes: [MeshNode] }

// A newly allocated node is always the last root and has no descendants.
// Link it directly instead of scanning siblings and ancestors for each part.
def attach_fresh(child: Node, parent: Node) -> void {
    child.world.roots.pop()
    child.parent = some(parent)
    parent.children += child
    child.dirty = true
}

/** Instantiate independent groups and overrides without copying meshes. */
def (w: World) add(model: Model) -> ModelNode {
    let node = w.group()
    let nodes: [Node] = []
    let meshes: [MeshNode] = []
    for part in model.parts {
        let group = w.group()
        group.local = part.local
        attach_fresh(group, part.parent < 0 ? node : nodes[part.parent])
        nodes += group
        for mesh in part.meshes {
            let placed = w.add(mesh)
            attach_fresh(placed.node, group)
            meshes += placed
        }
    }
    { node, model, nodes, meshes }
}

/** Return a uniquely named live group. For duplicate or unnamed nodes,
use the parallel model.parts and nodes arrays instead. */
def (instance: ModelNode) find_node(name: str) -> Node? {
    if !name { return none }
    let found: Node? = none
    for i in 0..len(instance.nodes) {
        if instance.model.parts[i].name == name {
            if found || !instance.nodes[i].alive { return none }
            found = some(instance.nodes[i])
        }
    }
    found
}
