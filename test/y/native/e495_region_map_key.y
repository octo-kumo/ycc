// expect-error: a reference made in this region is stored into memory that outlives it
let kept: {str => long} = {}
region {
    let key = "key" + 7 as str
    heap { kept[key] = 123 }
}
println(kept["key7"]!)
