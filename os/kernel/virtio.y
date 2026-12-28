// virtio -- the modern (1.0) virtio-over-PCI transport, polled.
//
// A device is a PCI function 1af4:(0x1040 + id). Its registers sit in memory BARs found through
// the vendor capabilities (common config, notify, device config); `virtio_probe` maps them.
// `virtio_start` runs the status handshake (only VIRTIO_F_VERSION_1 is negotiated). A queue is
// one physically contiguous page (descriptors, available ring, used ring; 64 entries) that the
// device is told about by physical address. There are no interrupts: the clock tick looks at the
// used rings (`virtio_used`), which costs a load per queue and keeps the driver small.
//
// Device handles are small integers into the arrays below (at most 4 devices, 8 queues).
import kernel;
import pci from "./pci.y";
import mapping from "./mmio.y";

// Virtio PCI common configuration. The 64-bit addresses are low/high
// register pairs: the transport requires two ordered 32-bit writes.
type CommonCfg = packed {
    device_select: u32, device_features: u32, driver_select: u32, driver_features: u32,
    msix: u16, queues: u16, status: u8, generation: u8,
    queue_select: u16, queue_size: u16, queue_msix: u16, queue_enable: u16, notify_off: u16,
    desc_lo: u32, desc_hi: u32, driver_lo: u32, driver_hi: u32, device_lo: u32, device_hi: u32
};
type Notify = packed { queue: u16 };
type Descriptor = packed { addr: long, size: u32, flags: u16, next: u16 };

const VQ_SIZE = 64;

const VS_ACK = 1;
const VS_DRIVER = 2;
const VS_DRIVER_OK = 4;
const VS_FEATURES_OK = 8;
const VS_FAILED = 128;

let vd_bdf: [long; 4] = [0; 4];
let vd_common: [long; 4] = [0; 4];
let vd_notify: [long; 4] = [0; 4];
let vd_mult: [long; 4] = [0; 4];
let vd_devcfg: [long; 4] = [0; 4];
let vd_n = 0;

// queues: the device, the ring addresses (virtual), the notify address and the used index we have seen
let vq_dev: [long; 8] = [0; 8];
let vq_desc: [long; 8] = [0; 8];
let vq_avail: [long; 8] = [0; 8];
let vq_used: [long; 8] = [0; 8];
let vq_note: [long; 8] = [0; 8];
let vq_seen: [long; 8] = [0; 8];
let vq_qi: [long; 8] = [0; 8];
let vq_n = 0;

/** Find the `nth` device with virtio id `id` (16 gpu, 18 input) and map its registers: a handle, or -1. */
def virtio_probe(id: long, nth: long) -> long {
    if (vd_n >= 4) { return 0 - 1; };
    let bdf = pci.pci_find_nth(6900, 4160 + id, nth);
    if (bdf < 0) { return 0 - 1; };
    pci.pci_enable_busmaster(bdf);
    let h = vd_n;
    let common = 0;
    let notify = 0;
    let mult = 0;
    let devcfg = 0;
    let p = pci.pci_cfg_read32(bdf, 52) & 255;
    let guard = 0;
    while (p >= 64 && guard < 48) {
        let w = pci.pci_cfg_read32(bdf, p);
        if ((w & 255) == 9) {
            let ty = (w >> 24) & 255;
            let bar = pci.pci_cfg_read32(bdf, p + 4) & 255;
            let off = pci.pci_cfg_read32(bdf, p + 8);
            let size = pci.pci_cfg_read32(bdf, p + 12);
            let base = pci.pci_bar_mem(bdf, bar);
            if (base != 0) {
                let va = mapping.mmio_map(base + off, size);
                if (va != 0) {
                    if (ty == 1 && size >= sizeof(CommonCfg) && (va & 3) == 0) { common = va; }
                    else if (ty == 2) { notify = va; mult = pci.pci_cfg_read32(bdf, p + 16); }
                    else if (ty == 4) { devcfg = va; };
                };
            };
        };
        p = (w >> 8) & 255;
        guard = guard + 1;
    };
    if (common == 0 || notify == 0) { return 0 - 1; };
    vd_bdf[h] = bdf;
    vd_common[h] = common;
    vd_notify[h] = notify;
    vd_mult[h] = mult;
    vd_devcfg[h] = devcfg;
    vd_n = vd_n + 1;
    h
};

def virtio_devcfg(h: long) -> long { vd_devcfg[h] };

/** Reset the device and take it through ACK, DRIVER and FEATURES_OK (VERSION_1 only); false on refusal. */
def virtio_start(h: long) -> bool {
    let c = mmio(CommonCfg, vd_common[h]);
    c.status = 0;
    let n = 0;
    while (c.status != 0 && n < 100000) { n = n + 1; };
    c.status = VS_ACK as u8;
    c.status = (VS_ACK | VS_DRIVER) as u8;
    c.device_select = 1;
    if ((c.device_features & 1) == 0) { c.status = VS_FAILED as u8; return false; };
    c.driver_select = 0;
    c.driver_features = 0;
    c.driver_select = 1;
    c.driver_features = 1;
    c.status = (VS_ACK | VS_DRIVER | VS_FEATURES_OK) as u8;
    if ((c.status & VS_FEATURES_OK) == 0) { c.status = VS_FAILED as u8; return false; };
    true
};

/** Make queue `qi` of device `h` (64 entries, one page): the queue handle, or -1. */
def virtio_queue(h: long, qi: long) -> long {
    if (vq_n >= 8) { return 0 - 1; };
    let c = mmio(CommonCfg, vd_common[h]);
    c.queue_select = qi as u16;
    let max = c.queue_size as long;
    if (max == 0) { return 0 - 1; };
    let size = VQ_SIZE;
    if (max < size) { size = max; };
    let phys = kernel.pages_alloc(4096);
    if (phys == 0) { return 0 - 1; };
    kernel.acct_add(kernel.ACCT_DEV, 4096);
    kernel.kzero_phys(phys, 4096);
    let va = kernel.DIRECT_BASE + phys;
    let q = vq_n;
    vq_n = vq_n + 1;
    vq_dev[q] = h;
    vq_desc[q] = va;
    vq_avail[q] = va + 1024;
    vq_used[q] = va + 2048;
    vq_seen[q] = 0;
    c.queue_size = size as u16;
    c.desc_lo = phys as u32;
    c.desc_hi = (phys >>> 32) as u32;
    c.driver_lo = (phys + 1024) as u32;
    c.driver_hi = ((phys + 1024) >>> 32) as u32;
    c.device_lo = (phys + 2048) as u32;
    c.device_hi = ((phys + 2048) >>> 32) as u32;
    c.queue_enable = 1;
    vq_note[q] = vd_notify[h] + c.notify_off * vd_mult[h];
    vq_qi[q] = qi;
    q
};

/** Tell the device the driver is ready (after every queue is set up). */
def virtio_ready(h: long) -> void {
    let c = mmio(CommonCfg, vd_common[h]);
    c.status = (VS_ACK | VS_DRIVER | VS_FEATURES_OK | VS_DRIVER_OK) as u8;
};

/** Descriptor `d` of queue `q`: a buffer at physical `addr`, `len` bytes, `flags` (1 next, 2 device-writes), `next`. */
def virtio_desc(q: long, d: long, addr: long, len: long, flags: long, next: long) -> void {
    let entry: *Descriptor = ptr_from(vq_desc[q] + d * sizeof(Descriptor));
    entry.addr = addr;
    entry.size = len as u32;
    entry.flags = flags as u16;
    entry.next = next as u16;
};

/** Offer the chain starting at descriptor `head` to the device and notify it. */
def virtio_submit(q: long, head: long) -> void {
    let a = vq_avail[q];
    let idx = kernel.peek_va16(a + 2);
    kernel.poke_va16(a + 4 + (idx % VQ_SIZE) * 2, head);
    kernel.poke_va16(a + 2, idx + 1);
    let notify = mmio(Notify, vq_note[q]);
    notify.queue = vq_qi[q] as u16;
};

/** Chains the device has finished since the last call: the head descriptor and the length written, one at a time (-1 when none). */
def virtio_used_head(q: long) -> long {
    let u = vq_used[q];
    let idx = kernel.peek_va16(u + 2);
    if (idx == (vq_seen[q] & 65535)) { return 0 - 1; };
    let e = u + 4 + (vq_seen[q] % VQ_SIZE) * 8;
    let head = kernel.peek_va32(e);
    vq_seen[q] = vq_seen[q] + 1;
    head
};

/** The byte count the device wrote for the chain `virtio_used_head` just returned. */
def virtio_used_len(q: long) -> long {
    let u = vq_used[q];
    kernel.peek_va32(u + 4 + ((vq_seen[q] - 1) % VQ_SIZE) * 8 + 4)
};
