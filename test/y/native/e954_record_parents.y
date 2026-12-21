// expect-error: cyclic record inheritance through 'A'
// expect-error: cyclic record inheritance through 'Self'
// expect-error: conflicting inherited field 'id'
// expect-error: conflicting inherited field 'active'
// expect-error: parent must be a record
// expect-error: unknown type 'Missing'
type A = {} extends B;
type B = {} extends C;
type C = {} extends A;
type Self = {} extends Self;
type Named = { id: str }
type Numbered = { id: long }
type Conflict = {} extends Named, Numbered;
type Flags = { active?: bool }
type Child = { active: bool } extends Flags;
type Scalar = long;
type Bad = {} extends Scalar;
type Unknown = {} extends Missing;
