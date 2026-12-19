#!/usr/bin/env python3
"""Finish the input trace with a core X11 auto-repeat and WM_DELETE_WINDOW.
Usage: xclose.py TITLE (python-xlib; DISPLAY)."""
import sys
from Xlib import X, XK, display, protocol

d = display.Display()
want = sys.argv[1].encode()

def find(win):
    n = win.get_wm_name()
    if n is not None and n.encode() == want if isinstance(n, str) else n == want:
        return win
    for c in win.query_tree().children:
        r = find(c)
        if r is not None:
            return r
    return None

w = find(d.screen().root)
if w is None:
    sys.exit("no window named %s" % sys.argv[1])
# An auto-repeat release and press share the same timestamp. Send them in
# one batch rather than sleeping and depending on the server's repeat rate.
key = d.keysym_to_keycode(XK.string_to_keysym("F2"))
for down, stamp in [(True, 100), (False, 200), (True, 200), (False, 300)]:
    event = protocol.event.KeyPress if down else protocol.event.KeyRelease
    w.send_event(event(time=stamp, root=d.screen().root, window=w, child=X.NONE,
                       root_x=40, root_y=50, event_x=40, event_y=50, state=0,
                       detail=key, same_screen=1),
                 event_mask=X.KeyPressMask if down else X.KeyReleaseMask)
ev = protocol.event.ClientMessage(
    window=w, client_type=d.intern_atom("WM_PROTOCOLS"),
    data=(32, [d.intern_atom("WM_DELETE_WINDOW"), X.CurrentTime, 0, 0, 0]))
w.send_event(ev, event_mask=0)
d.flush()
d.sync()
