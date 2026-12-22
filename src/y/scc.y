// Iterative Tarjan traversal. Each component precedes its callers.
def components(outs: [[long]]) -> [[long]] {
    let n = len(outs);
    let idx: [long] = [];
    let low: [long] = [];
    let on: [bool] = [];
    let groups: [[long]] = [];
    let stk: [long] = [];
    let cs: [long] = [];
    let cp: [long] = [];
    for i in 0..n {
        idx += -1;
        low += 0;
        on += false;
        stk += 0;
        cs += 0;
        cp += 0;
    };
    let next = 0;
    let sp = 0;
    for s in 0..n {
        if (idx[s] < 0) {
            idx[s] = next;
            low[s] = next;
            next++;
            stk[sp] = s;
            sp++;
            on[s] = true;
            cs[0] = s;
            cp[0] = 0;
            let d = 1;
            while (d > 0) {
                let v = cs[d - 1];
                let o = outs[v];
                if (cp[d - 1] < len(o)) {
                    let t = o[cp[d - 1]];
                    cp[d - 1] += 1;
                    if (idx[t] < 0) {
                        idx[t] = next;
                        low[t] = next;
                        next++;
                        stk[sp] = t;
                        sp++;
                        on[t] = true;
                        cs[d] = t;
                        cp[d] = 0;
                        d++;
                    } else if (on[t] && idx[t] < low[v]) {
                        low[v] = idx[t];
                    };
                } else {
                    d--;
                    if (d > 0 && low[v] < low[cs[d - 1]]) { low[cs[d - 1]] = low[v]; };
                    if (low[v] == idx[v]) {
                        let first = sp;
                        while (stk[first - 1] != v) { first--; };
                        first--;
                        groups += stk[first:sp];
                        while (sp > first) {
                            sp--;
                            on[stk[sp]] = false;
                        };
                    };
                };
            };
        };
    };
    groups
};
