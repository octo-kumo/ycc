// expect-error: 3:8: error: conflicting import 'util'
import std.math as util;
import util from "./m151.y";
