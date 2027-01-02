// expect-error: value field 'name' cannot contain str
type Label = str
type Bad = value { id: long, name: Label }
