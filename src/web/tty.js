// src/web/tty.js — a terminal for fds 0, 1 and 2.
//
// The host has no terminal of its own. When whoever embeds it shows one, this
// is the kernel's half: the termios a program reads and sets, the window size,
// and how long a raw read waits. The embedder draws the output, and asks `raw`
// and `echo` whether to send keys as they come or a line at a time.

import { E } from './abi.js';

const TCGETS = 0x5401;
const TCSETS = 0x5402; // TCSETSW and TCSETSF follow it
const TCSETSF = 0x5404;
const TIOCGWINSZ = 0x5413;
const TIOCSWINSZ = 0x5414;

const TERMIOS_SIZE = 36;
const LFLAG = 12;
const VTIME = 22;
const VMIN = 23;
const ICANON = 2;
const ECHO = 8;

// A Linux terminal as it is after login: cooked, echoing, UTF-8.
function defaultTermios() {
  const t = new Uint8Array(TERMIOS_SIZE);
  const dv = new DataView(t.buffer);
  dv.setUint32(0, 0x4500, true); // ICRNL IXON IUTF8
  dv.setUint32(4, 0x5, true); // OPOST ONLCR
  dv.setUint32(8, 0xbf, true); // B38400 CS8 CREAD
  dv.setUint32(LFLAG, 0x8a3b, true); // ISIG ICANON ECHO ECHOE ECHOK ECHOCTL ECHOKE IEXTEN
  t.set([3, 28, 127, 21, 4, 0, 1, 0, 17, 19, 26], 17);
  return t;
}

export class Tty {
  constructor(opts = {}) {
    this.termios = defaultTermios();
    this.onMode = opts.onMode || null;
    this.resize(opts.cols || 80, opts.rows || 24);
  }

  resize(cols, rows) {
    this.cols = Math.max(1, Math.min(1000, cols | 0));
    this.rows = Math.max(1, Math.min(1000, rows | 0));
  }

  get lflag() {
    return new DataView(this.termios.buffer).getUint32(LFLAG, true);
  }

  get raw() {
    return (this.lflag & ICANON) === 0;
  }

  get echo() {
    return (this.lflag & ECHO) !== 0;
  }

  // How long a read with nothing typed waits, in ms: Infinity for a line or
  // for VMIN > 0, else VTIME.
  readTimeout() {
    if (!this.raw || this.termios[VMIN] > 0) return Infinity;
    return this.termios[VTIME] * 100;
  }

  // `bytes(n)` is n writable bytes at the ioctl's argument, or null.
  ioctl(req, bytes) {
    if (req === TCGETS) {
      const out = bytes(TERMIOS_SIZE);
      if (out === null) return -E.EFAULT;
      out.set(this.termios);
      return 0;
    }
    if (req >= TCSETS && req <= TCSETSF) {
      const from = bytes(TERMIOS_SIZE);
      if (from === null) return -E.EFAULT;
      const was = this.lflag;
      this.termios.set(from);
      if (this.onMode && was !== this.lflag) this.onMode(this);
      return 0;
    }
    if (req === TIOCGWINSZ) {
      const out = bytes(8);
      if (out === null) return -E.EFAULT;
      out.fill(0);
      const dv = new DataView(out.buffer, out.byteOffset, 8);
      dv.setUint16(0, this.rows, true);
      dv.setUint16(2, this.cols, true);
      return 0;
    }
    return req === TIOCSWINSZ ? 0 : -E.ENOTTY;
  }
}
