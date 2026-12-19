import method_boxes;
def (b: method_boxes.Box) scale(factor: long = 2) -> method_boxes.Box {
    b.value *= factor;
    b
};
def (b: method_boxes.Box) reset() -> void { b.value = 0; };
def (b: method_boxes.Box) read() -> long { -1 };
