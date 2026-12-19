// expect-error: ambiguous extension method 'scale' on method_boxes.Box
import method_boxes;
import method_conflict;
import method_scale;
method_boxes.make(1).scale(2);
