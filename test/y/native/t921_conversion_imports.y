import { Color as Ink } from conv_colors;
import { from_number as apply } from conv_numbers;
type Shade = Ink;
let c = "blue" to Shade;
println(c!.n, " ", (c! to bool)!, " ", "red" to Ink == none);
println((200 to Shade)!.n, " ", 256 to Ink == none, " ", apply(10)!.n);
