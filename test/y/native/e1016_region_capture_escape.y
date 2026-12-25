// expect-error: region
let leaked: () -> long = () => 0;
region {
    for i in 0..3 {
        leaked = () => i;
    };
};
println(leaked());
