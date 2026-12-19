// expect-error: 3:19: error: conflicting import 'shared'
import { greet as shared } from m151;
import { point as shared } from "./m900.y";
