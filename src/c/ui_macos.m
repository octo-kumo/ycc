// Native host linked by the Apple SDK. The application owns its Y stack and
// event loop; AppKit, Core Text and Metal run on the process's main thread.
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <sched.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static NSString *utf8(long address, long n) {
    if (!n) return @"";
    return [[NSString alloc] initWithBytes:(const void *)address length:n encoding:NSUTF8StringEncoding] ?: @"";
}

// ui_event.y. AppKit delegates enqueue events; never re-enter the Y application.
enum { Key = 1, Text, Move, Button, Wheel, Resize, Focus, Close, Expose, Paste, Access };
typedef struct { long kind, a, b, c, d; } UIEvent;
static UIEvent events[512];
static unsigned head, tail;
static void post(long kind, long a, long b, long c, long d) {
    if (tail != head && (kind == Move || kind == Resize) && events[(tail - 1) % 512].kind == kind) --tail;
    if (tail - head < 512) events[tail++ % 512] = (UIEvent){kind, a, b, c, d};
}

static void pump(long ms) {
    NSDate *until = (head == tail && ms > 0) ? [NSDate dateWithTimeIntervalSinceNow:ms / 1000.] : NSDate.distantPast;
    for (;;) {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
        if (!e) break;
        [NSApp sendEvent:e];
        until = NSDate.distantPast;
        if (tail - head > 384) break;
    }
    [NSApp updateWindows];
}

// One pipeline, one draw per frame. Never overwrite an instance buffer while
// a submitted frame still references it. Atlas changes are much less frequent.
@interface UIFrames : NSObject {
    id<MTLDevice> device;
    id<MTLCommandQueue> commands;
    id<MTLRenderPipelineState> pipeline;
    id<MTLTexture> glyphs, images;
    id<MTLBuffer> batches[3];
    id<MTLCommandBuffer> submitted[3];
    unsigned next;
}
@property(nonatomic, readonly) CAMetalLayer *layer;
- (instancetype)initWithShader:(NSString *)source;
- (BOOL)draw:(const long *)args;
@end

@implementation UIFrames
- (id<MTLTexture>)texture:(MTLPixelFormat)format side:(NSUInteger)side {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:side height:side mipmapped:NO];
    desc.usage = MTLTextureUsageShaderRead;
    desc.storageMode = MTLStorageModeShared;
    return [device newTextureWithDescriptor:desc];
}
- (instancetype)initWithShader:(NSString *)source {
    if (!(self = [super init])) return nil;
    device = MTLCreateSystemDefaultDevice();
    if (!device) return nil;
    NSError *error = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:&error];
    if (!lib) { NSLog(@"std.ui: Metal: %@", error.localizedDescription); return nil; }
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [lib newFunctionWithName:@"ui_vertex"];
    desc.fragmentFunction = [lib newFunctionWithName:@"ui_fragment"];
    MTLRenderPipelineColorAttachmentDescriptor *out = desc.colorAttachments[0];
    out.pixelFormat = MTLPixelFormatBGRA8Unorm;
    out.blendingEnabled = YES;
    out.sourceRGBBlendFactor = out.sourceAlphaBlendFactor = MTLBlendFactorOne;
    out.destinationRGBBlendFactor = out.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    pipeline = [device newRenderPipelineStateWithDescriptor:desc error:&error];
    if (!pipeline) { NSLog(@"std.ui: Metal: %@", error.localizedDescription); return nil; }
    commands = [device newCommandQueue];
    glyphs = [self texture:MTLPixelFormatR8Unorm side:1024];
    images = [self texture:MTLPixelFormatRGBA8Unorm side:1];
    if (!commands || !glyphs || !images) return nil;
    _layer = [CAMetalLayer layer];
    _layer.device = device;
    _layer.pixelFormat = out.pixelFormat;
    _layer.opaque = YES;
    _layer.displaySyncEnabled = YES;
    return self;
}
- (BOOL)draw:(const long *)a {
    if (a[6] < a[7] || a[9] < a[10]) {
        [submitted[(next + 2) % 3] waitUntilCompleted];
        if (a[6] < a[7]) {
            [glyphs replaceRegion:MTLRegionMake2D(0, a[6], 1024, a[7] - a[6]) mipmapLevel:0
                       withBytes:(const void *)(a[5] + a[6] * 1024) bytesPerRow:1024];
        }
        if (a[9] < a[10]) {
            if (images.width == 1) images = [self texture:MTLPixelFormatRGBA8Unorm side:2048];
            if (!images) return NO;
            [images replaceRegion:MTLRegionMake2D(0, a[9], 2048, a[10] - a[9]) mipmapLevel:0
                       withBytes:(const void *)(a[8] + a[9] * 8192) bytesPerRow:8192];
        }
    }
    [submitted[next] waitUntilCompleted];
    if (submitted[next].status == MTLCommandBufferStatusError) return NO;
    NSUInteger size = a[1] * 64;
    if (batches[next].length < size) {
        batches[next] = [device newBufferWithLength:MAX(size * 2, 65536) options:MTLResourceStorageModeShared];
        if (!batches[next]) return NO;
    }
    if (size) memcpy(batches[next].contents, (const void *)a[0], size);
    id<CAMetalDrawable> drawable = [_layer nextDrawable];
    if (!drawable) return NO;
    id<MTLCommandBuffer> buffer = [commands commandBuffer];
    if (!buffer) return NO;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassColorAttachmentDescriptor *out = pass.colorAttachments[0];
    out.texture = drawable.texture;
    out.loadAction = MTLLoadActionClear;
    out.storeAction = MTLStoreActionStore;
    out.clearColor = MTLClearColorMake(((a[4] >> 16) & 255) / 255., ((a[4] >> 8) & 255) / 255., (a[4] & 255) / 255., 1);
    id<MTLRenderCommandEncoder> encoder = [buffer renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return NO;
    if (size) {
        int dims[2] = {(int)a[2], (int)a[3]};
        [encoder setRenderPipelineState:pipeline];
        [encoder setVertexBuffer:batches[next] offset:0 atIndex:0];
        [encoder setVertexBytes:dims length:sizeof(dims) atIndex:1];
        [encoder setFragmentTexture:glyphs atIndex:0];
        [encoder setFragmentTexture:images atIndex:1];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:a[1]];
    }
    [encoder endEncoding];
    [buffer presentDrawable:drawable];
    [buffer commit];
    submitted[next] = buffer;
    next = (next + 1) % 3;
    return YES;
}
@end

// NSAccessibility objects keep identity by Y element id across descriptions.
// Positions are view-relative until queried, so moving the window is free.
@interface UIControl : NSAccessibilityElement
@property(nonatomic) long identity;
@property(nonatomic) long flags;
@property(nonatomic) long kind;
@property(nonatomic) NSRect bounds;
@property(nonatomic, weak) NSView *view;
@property(nonatomic, strong) NSMutableArray<UIControl *> *items;
@end
@implementation UIControl
- (NSArray *)accessibilityChildren { return self.items; }
- (NSRect)accessibilityFrame {
    NSView *v = self.view;
    return [v.window convertRectToScreen:[v convertRect:self.bounds toView:nil]];
}
- (BOOL)isAccessibilityEnabled { return !(self.flags & 1); }
- (BOOL)isAccessibilityFocused { return (self.flags & 2) != 0; }
- (BOOL)isAccessibilitySelected { return (self.flags & 8) != 0; }
- (BOOL)isAccessibilityExpanded { return (self.flags & 16) != 0; }
- (BOOL)request:(long)action {
    if (![self isAccessibilityEnabled] || (self.kind > 9 && self.kind != 20 && self.kind != 25 && self.kind != 26)) return NO;
    post(Access, self.identity & 0xffffffff, self.identity >> 32, action, 0);
    return YES;
}
- (void)setAccessibilityFocused:(BOOL)on { if (on && !(self.flags & 2)) [self request:0]; }
- (BOOL)accessibilityPerformPress { return [self request:1]; }
- (BOOL)step:(int)vk {
    if ((self.kind != 9 && self.kind != 26) || ![self request:0]) return NO;
    post(Key, vk, 1, 0, 0);
    post(Key, vk, 0, 0, 0);
    return YES;
}
- (BOOL)accessibilityPerformIncrement { return [self step:0x27]; }
- (BOOL)accessibilityPerformDecrement { return [self step:0x25]; }
@end

@interface UIViewHost : NSView <NSWindowDelegate, NSApplicationDelegate, NSTextInputClient> {
    NSMutableData *pixels;
    long pixelWidth, pixelHeight;
    NSString *marked;
    NSTrackingArea *tracking;
    NSDictionary<NSNumber *, UIControl *> *byID;
    NSArray<UIControl *> *children, *allControls;
    UIControl *focused;
}
@property(nonatomic, strong) UIFrames *frames;
@property(nonatomic, strong) NSCursor *pointer;
@property(nonatomic) NSRect inputRect;
- (void)resize;
- (void)present:(const long *)args;
- (void)semantics:(const long *)args;
@end

@implementation UIViewHost
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)windowShouldClose:(NSWindow *)sender { post(Close, 0, 0, 0, 0); return NO; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    post(Close, 0, 0, 0, 0);
    return NSTerminateCancel;
}
- (void)windowDidBecomeKey:(NSNotification *)note { post(Focus, 1, 0, 0, 0); }
- (void)windowDidResignKey:(NSNotification *)note { post(Focus, 0, 0, 0, 0); }
- (void)windowDidResize:(NSNotification *)note { [self resize]; }
- (void)windowDidChangeBackingProperties:(NSNotification *)note { [self resize]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)note {
    if (self.window.occlusionState & NSWindowOcclusionStateVisible) post(Expose, 0, 0, 0, 0);
}
// The UI and this flipped view both start at the top left. AppKit's backing
// coordinate system does not: scale lengths without changing the Y axis.
- (NSPoint)pixelLocation:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat scale = self.window.backingScaleFactor;
    return NSMakePoint(p.x * scale, p.y * scale);
}
- (NSRect)logicalRect:(NSRect)r {
    CGFloat scale = self.window.backingScaleFactor;
    return NSMakeRect(r.origin.x / scale, r.origin.y / scale, r.size.width / scale, r.size.height / scale);
}
- (void)resize {
    CGFloat scale = self.window.backingScaleFactor;
    NSSize size = NSMakeSize(self.bounds.size.width * scale, self.bounds.size.height * scale);
    if (size.width < 1 || size.height < 1) return;
    self.frames.layer.contentsScale = scale;
    self.frames.layer.drawableSize = size;
    post(Resize, lround(size.width), lround(size.height), lround(64 * scale), 0);
    [self.inputContext invalidateCharacterCoordinates];
}
- (void)present:(const long *)a {
    if (self.frames) { self.frames = nil; self.layer = nil; self.wantsLayer = NO; }
    if (pixelWidth != a[2] || pixelHeight != a[3]) {
        pixelWidth = a[2]; pixelHeight = a[3];
        pixels = [NSMutableData dataWithLength:pixelWidth * pixelHeight * 4];
    }
    for (long y = a[5]; y < a[7]; ++y) {
        memcpy((uint32_t *)pixels.mutableBytes + y * pixelWidth + a[4],
               (const uint32_t *)a[0] + y * a[1] + a[4], (a[6] - a[4]) * 4);
    }
    [self setNeedsDisplayInRect:[self logicalRect:NSMakeRect(a[4], a[5], a[6] - a[4], a[7] - a[5])]];
}
- (void)drawRect:(NSRect)dirty {
    if (!pixels || self.frames) return;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(pixelWidth, pixelHeight, 8, 32, pixelWidth * 4, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst, data, NULL, false, kCGRenderingIntentDefault);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, 0, self.bounds.size.height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextDrawImage(ctx, self.bounds, image);
    CGContextRestoreGState(ctx);
    CGImageRelease(image);
    CGDataProviderRelease(data);
    CGColorSpaceRelease(space);
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:self.pointer ?: NSCursor.arrowCursor]; }
- (void)updateTrackingAreas {
    if (tracking) [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited |
        NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:tracking];
    [super updateTrackingAreas];
}
- (void)mouse:(NSEvent *)event button:(long)which down:(BOOL)down {
    NSPoint p = [self pixelLocation:event];
    post(which ? Button : Move, floor(p.x), floor(p.y), which, down);
}
- (void)mouseMoved:(NSEvent *)e { [self mouse:e button:0 down:NO]; }
- (void)mouseEntered:(NSEvent *)e { [self mouseMoved:e]; }
- (void)mouseExited:(NSEvent *)e { post(Move, -1, -1, 0, 0); }
- (void)mouseDragged:(NSEvent *)e { [self mouseMoved:e]; }
- (void)rightMouseDragged:(NSEvent *)e { [self mouseMoved:e]; }
- (void)mouseDown:(NSEvent *)e { [self mouse:e button:1 down:YES]; }
- (void)mouseUp:(NSEvent *)e { [self mouse:e button:1 down:NO]; }
- (void)rightMouseDown:(NSEvent *)e { [self mouse:e button:2 down:YES]; }
- (void)rightMouseUp:(NSEvent *)e { [self mouse:e button:2 down:NO]; }
- (void)otherMouseDown:(NSEvent *)e { [self mouse:e button:4 down:YES]; }
- (void)otherMouseUp:(NSEvent *)e { [self mouse:e button:4 down:NO]; }
- (void)scrollWheel:(NSEvent *)e {
    NSPoint p = [self pixelLocation:e];
    CGFloat step = e.hasPreciseScrollingDeltas ? 64 : 64 * 36;
    post(Wheel, floor(p.x), floor(p.y), lround(-step * e.scrollingDeltaX), lround(-step * e.scrollingDeltaY));
}
static long modifiers(NSEvent *e) {
    NSEventModifierFlags m = e.modifierFlags;
    return ((m & NSEventModifierFlagShift) ? 1 : 0) | ((m & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) ? 2 : 0)
        | ((m & NSEventModifierFlagOption) ? 4 : 0);
}
static long keyCode(NSEvent *e) {
    switch (e.keyCode) {
        case 36: case 76: return 13; case 48: return 9; case 49: return 32;
        case 51: return 8; case 53: return 27; case 117: return 46;
        case 123: return 37; case 124: return 39; case 125: return 40; case 126: return 38;
        case 115: return 36; case 119: return 35; case 116: return 33; case 121: return 34;
    }
    NSString *s = e.charactersIgnoringModifiers.uppercaseString;
    if (!s.length) return 0;
    unichar c = [s characterAtIndex:0];
    if (c >= NSF1FunctionKey && c <= NSF12FunctionKey) return 112 + c - NSF1FunctionKey;
    return c < 128 ? c : 0;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagCommand) && keyCode(event) != 'Q') { [self keyDown:event]; return YES; }
    return [super performKeyEquivalent:event];
}
- (void)keyDown:(NSEvent *)e {
    long mods = modifiers(e);
    if (![self hasMarkedText]) post(Key, keyCode(e), 1, mods, e.isARepeat);
    if (!(mods & 2)) [self interpretKeyEvents:@[e]];
}
- (void)keyUp:(NSEvent *)e { post(Key, keyCode(e), 0, modifiers(e), 0); }
- (void)flagsChanged:(NSEvent *)e { post(Key, 0, 0, modifiers(e), 0); }
- (void)doCommandBySelector:(SEL)selector { /* Key events already carry editing commands. */ }
- (BOOL)hasMarkedText { return marked.length != 0; }
- (NSRange)markedRange { return marked.length ? NSMakeRange(0, marked.length) : NSMakeRange(NSNotFound, 0); }
- (NSRange)selectedRange { return NSMakeRange(marked.length, 0); }
- (void)setMarkedText:(id)s selectedRange:(NSRange)selected replacementRange:(NSRange)replacement {
    marked = [s isKindOfClass:NSAttributedString.class] ? [s string] : s;
}
- (void)unmarkText { marked = nil; }
- (NSArray *)validAttributesForMarkedText { return @[]; }
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r actualRange:(NSRangePointer)actual {
    NSRange range = NSIntersectionRange(r, NSMakeRange(0, marked.length));
    if (!range.length) return nil;
    if (actual) *actual = range;
    return [[NSAttributedString alloc] initWithString:[marked substringWithRange:range]];
}
- (NSUInteger)characterIndexForPoint:(NSPoint)p { return NSNotFound; }
- (NSRect)firstRectForCharacterRange:(NSRange)r actualRange:(NSRangePointer)actual {
    if (actual) *actual = r;
    return [self.window convertRectToScreen:[self convertRect:self.inputRect toView:nil]];
}
- (void)insertText:(id)value replacementRange:(NSRange)replacement {
    marked = nil;
    NSString *s = [value isKindOfClass:NSAttributedString.class] ? [value string] : value;
    for (NSUInteger i = 0; i < s.length; ++i) {
        UTF32Char c = [s characterAtIndex:i];
        if (CFStringIsSurrogateHighCharacter(c) && i + 1 < s.length) {
            unichar lo = [s characterAtIndex:i + 1];
            if (CFStringIsSurrogateLowCharacter(lo)) { c = CFStringGetLongCharacterForSurrogatePair(c, lo); ++i; }
        }
        if (c >= 32 && c != 127 && !(c >= 0xf700 && c <= 0xf8ff)) post(Text, c, 0, 0, 0);
    }
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityRole { return NSAccessibilityGroupRole; }
- (NSArray *)accessibilityChildren { return children; }
- (id)accessibilityFocusedUIElement { return focused ?: self; }
- (id)accessibilityHitTest:(NSPoint)p {
    for (UIControl *item in allControls.reverseObjectEnumerator) if (NSPointInRect(p, item.accessibilityFrame)) return item;
    return self;
}
- (void)semantics:(const long *)a {
    static NSString *const roles[] = {@"AXUnknown", @"AXButton", @"AXLink", @"AXCheckBox", @"AXCheckBox", @"AXRadioButton",
        @"AXTextField", @"AXPopUpButton", @"AXRadioButton", @"AXSlider", @"AXProgressIndicator", @"AXHeading", @"AXStaticText",
        @"AXStaticText", @"AXImage", @"AXGroup", @"AXTabGroup", @"AXGroup", @"AXStaticText",
        @"AXTable", @"AXRow", @"AXCell", @"AXCell", @"AXRow", @"AXList", @"AXMenuItem", @"AXSplitter"};
    const long *nodes = (const long *)a[0];
    const uint16_t *rects = (const uint16_t *)a[2];
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:a[1]];
    NSMutableArray *roots = [NSMutableArray array];
    NSMutableDictionary *map = [NSMutableDictionary dictionaryWithCapacity:a[1]];
    UIControl *nextFocus = nil;
    for (long i = 0; i < a[1]; ++i) {
        const long *n = nodes + i * 8;
        const uint16_t *r = rects + i * 4;
        NSNumber *key = @(n[0]);
        long role = n[1], flags = n[2];
        UIControl *el = byID[key] ?: [UIControl new];
        el.identity = n[0]; el.kind = role; el.flags = flags;
        el.view = self;
        [el.items removeAllObjects];
        long parent = n[7] >> 32;
        if (parent) {
            UIControl *group = list[parent - 1];
            if (!group.items) group.items = [NSMutableArray array];
            [group.items addObject:el];
            el.accessibilityParent = group;
        } else {
            [roots addObject:el];
            el.accessibilityParent = self;
        }
        el.accessibilityRole = (role == 6 && (flags & 32)) ? NSAccessibilityComboBoxRole :
            (role == 6 && (flags & 64)) ? NSAccessibilityTextAreaRole : roles[role];
        el.accessibilitySubrole = role == 15 ? NSAccessibilityDialogSubrole : (flags & 128) ? NSAccessibilitySecureTextFieldSubrole : nil;
        el.bounds = [self logicalRect:NSMakeRect(r[0], r[1], MAX(0, r[2] - r[0]), MAX(0, r[3] - r[1]))];
        NSString *name = utf8(n[3], n[4]);
        BOOL announce = (role == 13 || role == 18) && ![el.accessibilityLabel isEqualToString:name];
        el.accessibilityLabel = name;
        if (role >= 3 && role <= 5) el.accessibilityValue = @((flags & 4) != 0);
        else if (role == 8) el.accessibilityValue = @((flags & 8) != 0);
        else if (role == 9 || role == 10 || role == 26) {
            el.accessibilityMinValue = @0; el.accessibilityMaxValue = @100;
            el.accessibilityValue = @(utf8(n[5], n[6]).integerValue);
        } else if (role == 6 || role == 7) el.accessibilityValue = (flags & 128) ? @"" : utf8(n[5], n[6]);
        else if (role == 12 || role == 13 || role == 18) el.accessibilityValue = name;
        if (flags & 2) nextFocus = el;
        [list addObject:el]; map[key] = el;
        if (announce) NSAccessibilityPostNotificationWithUserInfo(self, NSAccessibilityAnnouncementRequestedNotification,
            @{ NSAccessibilityAnnouncementKey: name, NSAccessibilityPriorityKey: @(role == 18 ? NSAccessibilityPriorityHigh : NSAccessibilityPriorityMedium) });
    }
    BOOL changed = ![allControls isEqualToArray:list];
    children = roots; allControls = list; byID = map;
    if (changed) NSAccessibilityPostNotification(self, NSAccessibilityLayoutChangedNotification);
    if (nextFocus != focused) {
        focused = nextFocus;
        NSAccessibilityPostNotification(focused ?: self, NSAccessibilityFocusedUIElementChangedNotification);
    }
}
@end

static NSWindow *window;
static UIViewHost *view;
static NSData *pasted;

static long openWindow(const long *a) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSRect bounds = NSMakeRect(0, 0, a[5], a[6]);
    window = [[NSWindow alloc] initWithContentRect:bounds styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    if (!window) return 0;
    window.releasedWhenClosed = NO;
    window.title = utf8(a[0], a[1]);
    view = [[UIViewHost alloc] initWithFrame:bounds];
    if (a[4]) {
        NSString *shader = [utf8(a[7], a[8]) stringByAppendingString:utf8(a[2], a[3])];
        view.frames = [[UIFrames alloc] initWithShader:shader];
        if (view.frames) { view.layer = view.frames.layer; view.wantsLayer = YES; }
    }
    window.contentView = view;
    window.delegate = view;
    window.acceptsMouseMovedEvents = YES;
    NSApp.delegate = view;
    NSMenu *bar = [NSMenu new];
    NSMenuItem *app = [NSMenuItem new];
    [bar addItem:app];
    app.submenu = [NSMenu new];
    [app.submenu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = bar;
    [NSApp finishLaunching];
    [window center];
    [window makeFirstResponder:view];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [view resize];
    return view.frames ? 1 : 2;
}

// Core Text handles script fallback and colour emoji. Return straight alpha
// for image_put, or a single coverage channel for the glyph atlas.
static long glyph(const long *a) {
    UTF32Char cp = (UTF32Char)a[0];
    NSString *s = [[NSString alloc] initWithBytes:&cp length:4 encoding:NSUTF32LittleEndianStringEncoding];
    CGFloat px = a[1] / 64.;
    long side = ceil(px * 1.6) + 4;
    if (!s || side * side * (a[4] ? 4 : 1) > a[3]) return 0;
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:s attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:px]}];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, side, side, 8, side * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) { CFRelease(line); return 0; }
    long y = lround(side * .72);
    CGContextSetTextPosition(ctx, floor((side - CTLineGetTypographicBounds(line, NULL, NULL, NULL)) / 2.), side - y);
    CTLineDraw(line, ctx);
    const uint8_t *from = CGBitmapContextGetData(ctx);
    uint8_t *to = (uint8_t *)a[2];
    for (long i = 0; i < side * side; ++i, from += 4) {
        unsigned alpha = from[3];
        if (a[4]) for (int c = 0; c < 3; ++c) *to++ = alpha ? MIN(255, from[c] * 255 / alpha) : 0;
        *to++ = alpha;
    }
    CGContextRelease(ctx);
    CFRelease(line);
    long dx = lround(((cp >= 0x2e80 ? px : px * 5 / 8) - side) / 2.);
    return side | side << 12 | (dx + 2048) << 24 | (2048 - y) << 36;
}

// Keep handles distinct from function pointers. Validate arity before reading
// arguments: os_call is available to Y programs outside std.ui as well.
static const struct { const char *name; int argc; } symbols[] = {
    {"appkit.open", 9}, {"ui.wait", 1}, {"ui.poll", 2}, {"ui.frame", 13}, {"ui.pixels", 8},
    {"ui.title", 2}, {"ui.cursor", 1}, {"ui.dark", 1}, {"ui.type", 4}, {"ui.copy", 2},
    {"ui.paste", 0}, {"ui.pasted", 2}, {"ui.link", 2}, {"ui.glyph", 5}, {"ui.close", 0},
    {"ui.semantics", 3}, {"ui.reduced", 0}, {"ui.contrast", 0}
};
static const long symbolCount = sizeof(symbols) / sizeof(symbols[0]);
static long hostCall(long id, const long *a, long count) {
    if (id <= 0 || id > symbolCount || count != symbols[id - 1].argc) return -22;
    switch (id) {
        case 1: return openWindow(a);
        case 2: pump(a[0]); break;
        case 3: {
            pump(0);
            long n = MIN(a[1], tail - head);
            for (long i = 0; i < n; ++i) ((UIEvent *)a[0])[i] = events[head++ % 512];
            return n;
        }
        case 4:
            if (!(window.occlusionState & NSWindowOcclusionStateVisible)) pump(100);
            return [view.frames draw:a] ? 0 : -1;
        case 5: [view present:a]; break;
        case 6: window.title = utf8(a[0], a[1]); break;
        case 7: {
            NSArray *cursors = @[NSCursor.arrowCursor, NSCursor.pointingHandCursor, NSCursor.IBeamCursor,
                NSCursor.resizeLeftRightCursor, NSCursor.resizeUpDownCursor, NSCursor.openHandCursor, NSCursor.operationNotAllowedCursor];
            view.pointer = cursors[(a[0] >= 0 && a[0] < 7) ? a[0] : 0];
            [window invalidateCursorRectsForView:view];
            break;
        }
        case 8: window.appearance = [NSAppearance appearanceNamed:a[0] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]; break;
        case 9:
            view.inputRect = [view logicalRect:NSMakeRect(a[0], a[1], a[2], a[3])];
            if (!a[2]) [view.inputContext discardMarkedText];
            [view.inputContext invalidateCharacterCoordinates];
            break;
        case 10:
            [NSPasteboard.generalPasteboard clearContents];
            [NSPasteboard.generalPasteboard setString:utf8(a[0], a[1]) forType:NSPasteboardTypeString];
            break;
        case 11:
            pasted = [[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] dataUsingEncoding:NSUTF8StringEncoding];
            if (pasted.length) post(Paste, 0, 0, 0, 0);
            break;
        case 12: {
            long n = MIN((long)pasted.length, a[1]);
            if (n > 0) memcpy((void *)a[0], pasted.bytes, n);
            pasted = nil;
            return n;
        }
        case 13: {
            NSURL *url = [NSURL URLWithString:utf8(a[0], a[1])];
            if (url && [@[@"http", @"https", @"mailto"] containsObject:url.scheme.lowercaseString]) [NSWorkspace.sharedWorkspace openURL:url];
            break;
        }
        case 14: return glyph(a);
        case 15:
            window.delegate = nil; NSApp.delegate = nil;
            [window close]; window = nil; view = nil; pasted = nil;
            head = tail = 0;
            break;
        case 16: [view semantics:a]; break;
        case 17: return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        case 18: return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    }
    return 0;
}

// The shared prelude uses Linux syscall identities. Translate only the host
// services provided here; a Linux number is never passed to the Darwin kernel.
static long result(long r) { return r < 0 ? -errno : r; }
static int dirfdFor(long fd) { return fd == -100 ? AT_FDCWD : (int)fd; }
static int openFlags(long flags) {
    int f = flags & 3;
    if (flags & 64) f |= O_CREAT;
    if (flags & 128) f |= O_EXCL;
    if (flags & 512) f |= O_TRUNC;
    if (flags & 1024) f |= O_APPEND;
    if (flags & 2048) f |= O_NONBLOCK;
    if (flags & 65536) f |= O_DIRECTORY;
    if (flags & 131072) f |= O_NOFOLLOW;
    if (flags & 524288) f |= O_CLOEXEC;
    return f;
}
long ui_host_syscall(long nr, long a, long b, long c, long d, long e, long f) {
    switch (nr) {
        case 0: return result(read((int)a, (void *)b, c));
        case 1: return result(write((int)a, (const void *)b, c));
        case 3: return result(close((int)a));
        case 8: return result(lseek((int)a, b, (int)c));
        case 9: {
            int flags = (d & 1) ? MAP_SHARED : MAP_PRIVATE;
            if (d & 32) flags |= MAP_ANON;
            if (d & 16) return -22;
            void *ptr = mmap((void *)a, b, (int)c, flags, (int)e, f);
            return ptr == MAP_FAILED ? -errno : (long)ptr;
        }
        case 10: return result(mprotect((void *)a, b, (int)c));
        case 11: return result(munmap((void *)a, b));
        case 24: return result(sched_yield());
        case 35: return result(nanosleep((const struct timespec *)a, NULL));
        case 39: return getpid();
        case 60: case 231: exit((int)a);
        case 74: return result(fsync((int)a));
        case 79: return getcwd((char *)a, b) ? (long)strlen((char *)a) + 1 : -errno;
        case 80: return result(chdir((const char *)a));
        case 90: return result(chmod((const char *)a, (mode_t)b));
        case 228: return result(clock_gettime(a == 0 ? CLOCK_REALTIME : CLOCK_MONOTONIC, (struct timespec *)b));
        case 257: return result(openat(dirfdFor(a), (const char *)b, openFlags(c), (mode_t)d));
        case 258: return result(mkdirat(dirfdFor(a), (const char *)b, (mode_t)c));
        case 262: {
            struct stat st;
            if (fstatat(dirfdFor(a), (const char *)b, &st, (d & 256) ? AT_SYMLINK_NOFOLLOW : 0) != 0) return -errno;
            long *out = (long *)c;
            out[3] = st.st_mode; out[6] = st.st_size;
            return 0;
        }
        case 263: return result(unlinkat(dirfdFor(a), (const char *)b, (c & 512) ? AT_REMOVEDIR : 0));
        case 264: return result(renameat(dirfdFor(a), (const char *)b, dirfdFor(c), (const char *)d));
        case 267: {
            if (!strcmp((const char *)b, "/proc/self/exe")) {
                uint32_t n = (uint32_t)d;
                return _NSGetExecutablePath((char *)c, &n) ? -34 : (long)strlen((char *)c);
            }
            return result(readlinkat(dirfdFor(a), (const char *)b, (char *)c, d));
        }
        case 318: arc4random_buf((void *)a, b); return b;
        case 22785:
            for (long i = 0; i < symbolCount; ++i) {
                const char *name = symbols[i].name;
                if ((long)strlen(name) == b && !memcmp(name, (const void *)a, b)) return i + 1;
            }
            return 0;
        case 22786: @autoreleasepool { return hostCall(a, (const long *)b, c); }
        default: return -38;
    }
}

extern void start(long *stack) __attribute__((noreturn));
int main(int argc, char **argv, char **envp) {
    size_t page = getpagesize(), size = 16 * 1024 * 1024;
    unsigned char *base = mmap(NULL, size + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (base == MAP_FAILED || mprotect(base, page, PROT_NONE)) { perror("Y stack"); return 1; }
    size_t n = 0;
    while (envp[n]) ++n;
    long *stack = (long *)(base + size + page) - (argc + n + 5);
    stack[0] = argc;
    memcpy(stack + 1, argv, (argc + 1) * sizeof(char *));
    memcpy(stack + argc + 2, envp, (n + 1) * sizeof(char *));
    // argv, envp and an empty auxiliary vector, followed by the end of the mapping.
    @autoreleasepool { start(stack); }
}
