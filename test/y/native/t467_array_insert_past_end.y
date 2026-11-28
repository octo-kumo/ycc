let values: [byte] = [];
values.insert(0, 10);
values.insert(values.length, 20);
print(values.length == 2 && values[0] == 10 && values[1] == 20);
values.insert(3, 30);
