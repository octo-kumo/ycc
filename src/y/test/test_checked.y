import tags from "../tags.y";
import lexer from "../lexer.y";
import parser from "../parser.y";
import facts from "../checked.y";

test page_boundaries {
    let cu = facts.checked_new(2047)
    let id = facts.fresh_eid(cu)
    assert id == 2048
    let n: Node = { eid: id, k: K.num, line: 1, col: 1, v: "1" }
    facts.checked_set_type(cu, n, { k: K.tlong })
    facts.checked_set_alloc(cu, n, 1)
    facts.checked_set_alloc(cu, n, 2)
    assert facts.checked_alloc(cu, n)
    assert facts.checked_ctx(cu, n) == 3
    assert facts.flags_at(cu, 2047) == 0
    facts.needed_until(cu, 1024, 1)
    facts.needed_until(cu, 2047, 0)
    facts.needed_until(cu, id, 2)
    let ends = facts.release_schedule(cu, 2)
    assert !len(ends[0])
    assert ends[1] == [1]
    facts.release_pages(cu, ends[1])
    assert !len(cu.pages[1].types)
    assert facts.checked_type(cu, n).k == K.tlong
}

test body_batches {
    let src = "def left(n: long) -> long { if n > 0 { right(n-1) } else { 5 } }; "
        + "def right(n: long) -> long { let a = [n, 2]; left(a[0]) };"
    let ast = parser.parse_program(lexer.tokenize(src))
    let eager = facts.assign_eids(parser.parse_program(lexer.tokenize(src)))
    let index: BodyIndex = { cu: facts.checked_empty(), ids: { next: 1 } }
    let a = facts.index_stmt(index, ast.stmts[0]) as Decl
    let b = facts.index_stmt(index, ast.stmts[1]) as Decl
    let left = a.v as Func
    let right = b.v as Func
    let cu = index.cu
    assert index.ids.next == eager.max_eid
    assert len(cu.store.cold) == 2
    assert !len((left.body as Block).stmts)
    facts.open_func(cu, right)
    assert right.body.eid == ((eager.ast.stmts[1] as Decl).v as Func).body.eid
    let first = right.body
    let saved = facts.keep_source(cu, first)
    facts.open_stmt(cu, a)
    assert !len((right.body as Block).stmts)
    assert first == left.body
    assert len((saved as Block).stmts) == 2
    let cond = ((left.body as Block).stmts[0] as If).cond as Bin
    assert cond.op == ">"
    cond.op = ">="
    facts.save_body(cu, left)
    facts.pin_body(cu, right)
    facts.open_func(cu, left)
    assert (((left.body as Block).stmts[0] as If).cond as Bin).op == ">="
    assert len((right.body as Block).stmts) == 2
    assert len(cu.store.cold) == 1
}
