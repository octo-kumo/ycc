// expect-error: ambiguous extension method 'scale' on method_boxes.Box
import method_boxes;
import method_scale;
import method_conflict;
method_boxes.make(1).scale();
