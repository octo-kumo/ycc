// expect-error: duplicate enum case
enum Item { Disk { id: long }, Disk { id: long } };
