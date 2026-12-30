// The parts of macOS the `ui` library has no API for: the menu-bar icon, a hotkey that works while
// the window is hidden, and background jobs. Everything that happens here is queued as one text
// message and announced on a pipe, which the app loop watches.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdint.h>
#include <unistd.h>

static NSMutableArray<NSData *> *inbox;
static int wake[2] = { -1, -1 };
static NSStatusItem *item;

static void post(NSString *kind, NSData *body) {
    NSMutableData *m = [[kind dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [m appendData:body];
    @synchronized (inbox) { [inbox addObject:m]; }
    (void)write(wake[1], "x", 1);
}

static void renew_menu(void);

@interface BunkaiTray : NSObject <NSTextViewDelegate, NSMenuDelegate>
@end
@implementation BunkaiTray
- (void)mouseEntered:(NSEvent *)e { (void)e; [item.button performClick:nil]; }
// The tracking area sends this too; without a handler AppKit throws and the app dies.
- (void)mouseExited:(NSEvent *)e { (void)e; }
// Opening Bunkai (Spotlight, Finder, `open`) while it already runs. `ui` drops this event.
- (void)reopen:(NSAppleEventDescriptor *)e reply:(NSAppleEventDescriptor *)r { (void)e; (void)r; post(@"show\n", NSData.data); }
- (void)show:(NSMenuItem *)i {
    post(@"show\n", [(i.representedObject ?: @"") dataUsingEncoding:NSUTF8StringEncoding]);
}
// A text view keeps Escape, and at times ⌘⏎, for itself; both should work there like everywhere else.
- (BOOL)textView:(NSTextView *)v doCommandBySelector:(SEL)c {
    NSEvent *e = NSApp.currentEvent;
    BOOL send = c == @selector(noop:) && e.type == NSEventTypeKeyDown && e.modifierFlags & NSEventModifierFlagCommand && [e.charactersIgnoringModifiers isEqual:@"\r"];
    if (!send && c != @selector(cancelOperation:)) return NO;
    [v.window.sheetParent endSheet:v.window returnCode:send ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn];
    return YES;
}
- (void)menuWillOpen:(NSMenu *)m { (void)m; renew_menu(); }
- (void)settings:(id)s { (void)s; post(@"settings\n", NSData.data); }
- (void)quit:(id)s { (void)s; post(@"quit\n", NSData.data); }
@end
static BunkaiTray *tray;

// macOS moves the window for any click in its top 32 points, but the search box and more are there.
// The window's content now keeps its clicks, and this view moves the window where nothing else is:
// beside the window's buttons, and in the gap along the top (`SIDE_W`, `TITLE_H` and `GAP` in view.blood).
@interface BunkaiGrip : NSView
@end
@implementation BunkaiGrip
- (NSView *)hitTest:(NSPoint)at {
    NSPoint p = [self convertPoint:at fromView:self.superview];
    CGFloat down = self.bounds.size.height - p.y;
    return NSPointInRect(p, self.bounds) && (down < 10 || p.x < 210) ? self : nil;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { (void)e; return YES; }
- (void)mouseDown:(NSEvent *)e {
    if (e.clickCount < 2) { [self.window performWindowDragWithEvent:e]; return; }
    // As set under System Settings > Desktop & Dock.
    NSString *what = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
    if ([what isEqual:@"Minimize"]) [self.window performMiniaturize:nil];
    else if (![what isEqual:@"None"]) [self.window performZoom:nil];
}
@end

static BOOL keeps_clicks(id me, SEL c) { (void)me; (void)c; return NO; }

static void add_grip(NSWindow *w) {
    NSView *all = w.contentView;
    class_replaceMethod(all.class, @selector(mouseDownCanMoveWindow), (IMP)keeps_clicks, "c@:");
    NSRect r = all.bounds;
    BunkaiGrip *g = [[BunkaiGrip alloc] initWithFrame:NSMakeRect(0, all.isFlipped ? 0 : r.size.height - 36, r.size.width, 36)];
    g.autoresizingMask = NSViewWidthSizable | (all.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin);
    [all addSubview:g];
}

// The spinner in the bottom bar, which macOS turns without any work for the app. `ui.kit.spinner` draws
// the whole window again on every refresh of the screen, which takes 14% CPU.
@interface BunkaiSpinner : NSView
@end
@implementation BunkaiSpinner
- (NSView *)hitTest:(NSPoint)at { (void)at; return nil; }
@end
static BunkaiSpinner *spinner;
static CAShapeLayer *arc;

// In the empty spot that `draw_footer` in view.blood leaves for it.
static void add_spinner(NSWindow *w) {
    NSView *all = w.contentView;
    NSRect r = all.bounds;
    CGFloat size = 14, right = 24, up = 22;
    spinner = [[BunkaiSpinner alloc] initWithFrame:NSMakeRect(r.size.width - right - size, all.isFlipped ? r.size.height - up - size : up, size, size)];
    spinner.autoresizingMask = NSViewMinXMargin | (all.isFlipped ? NSViewMinYMargin : NSViewMaxYMargin);
    spinner.wantsLayer = YES;
    spinner.hidden = YES;
    arc = [CAShapeLayer layer];
    arc.frame = spinner.bounds;
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddArc(p, NULL, size / 2, size / 2, (size - 1.75) / 2, 0, 1.5 * M_PI, false);
    arc.path = p;
    CGPathRelease(p);
    arc.fillColor = nil;
    arc.strokeColor = [NSColor colorWithSRGBRed:0xa7 / 255.0 green:0x8b / 255.0 blue:0xfa / 255.0 alpha:1].CGColor; // VIOLET
    arc.lineWidth = 1.75;
    arc.lineCap = kCALineCapRound;
    arc.contentsScale = w.backingScaleFactor;
    [spinner.layer addSublayer:arc];
    [all addSubview:spinner];
}

void bunkai_spin(int32_t on) {
    spinner.hidden = !on;
    [arc removeAllAnimations];
    if (!on) return;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    a.toValue = @(-2 * M_PI);
    a.duration = 1.1;
    a.repeatCount = HUGE_VALF;
    a.removedOnCompletion = NO; // Or it stands still after the window was hidden.
    // Smooth, without the extra work for macOS of 120 on a ProMotion screen.
    a.preferredFrameRateRange = CAFrameRateRangeMake(60, 60, 60);
    [arc addAnimation:a forKey:@"spin"];
}

static OSStatus on_hotkey(EventHandlerCallRef c, EventRef e, void *u) {
    (void)c; (void)u;
    EventHotKeyID hk;
    if (GetEventParameter(e, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof hk, NULL, &hk) != noErr
        || hk.signature != 'Bnki') return eventNotHandledErr;
    post(@"hotkey\n", NSData.data);
    return noErr;
}

// Call once, after the window opened (NSApp exists). Returns the pipe to watch, or -1.
int32_t bunkai_start(void) {
    if (item) return wake[0];
    if (pipe(wake) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(wake[i], F_SETFD, FD_CLOEXEC);
        fcntl(wake[i], F_SETFL, O_NONBLOCK);
    }
    inbox = [NSMutableArray array];
    for (NSWindow *w in NSApp.windows) if (w.canBecomeKeyWindow) { add_grip(w); add_spinner(w); }
    tray = [BunkaiTray new];
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    item.button.image = [NSImage imageWithSystemSymbolName:@"arrow.triangle.branch" accessibilityDescription:@"Bunkai"];
    [item.button addTrackingArea:[[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
               owner:tray userInfo:nil]];
    [NSAppleEventManager.sharedAppleEventManager setEventHandler:tray andSelector:@selector(reopen:reply:)
                                                   forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
    // With `ui`'s own event loop no window has the keyboard after a dialog closes, until a click.
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidEndSheetNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { [(NSWindow *)n.object makeKeyWindow]; }];
    EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallApplicationEventHandler(on_hotkey, 1, &spec, NULL, NULL);
    EventHotKeyRef ref;
    EventHotKeyID hk = { 'Bnki', 1 };
    if (RegisterEventHotKey(kVK_ANSI_B, controlKey | optionKey, hk, GetApplicationEventTarget(), 0, &ref) != noErr)
        NSLog(@"Bunkai: another app already uses Control-Option-B");
    return wake[0];
}

static NSMenuItem *entry(NSString *title, SEL action, NSString *path) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    i.target = tray;
    i.representedObject = path;
    return i;
}

static NSTimeInterval menu_time;

// One line per entry: `P<TAB>project`, then its worktrees as `T<TAB>path<TAB>label`.
void bunkai_menu(const uint8_t *text, size_t len) {
    static NSString *shown;
    menu_time = NSProcessInfo.processInfo.systemUptime;
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    // Filling it again closes a submenu that someone is in.
    if ([s isEqual:shown]) return;
    shown = s;
    NSMenu *menu = item.menu ?: [NSMenu new], *sub = nil;
    menu.delegate = tray;
    [menu removeAllItems];
    for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
        if (f.count == 2) {
            NSMenuItem *p = [[NSMenuItem alloc] initWithTitle:f[1] action:nil keyEquivalent:@""];
            p.submenu = sub = [NSMenu new];
            [menu addItem:p];
        } else if (f.count == 3) {
            [sub addItem:entry(f[2], @selector(show:), f[1])];
        }
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:entry(@"Open Bunkai   ⌃⌥B", @selector(show:), @"")];
    [menu addItem:entry(@"Settings…   ⌘,", @selector(settings:), nil)];
    [menu addItem:entry(@"Quit Bunkai", @selector(quit:), nil)];
    item.menu = menu;
}

// Runs this same program with these arguments and hands over its stdout, on another thread.
static void run_self(NSArray<NSString *> *args, void (^done)(NSData *)) {
    NSTask *t = [NSTask new];
    t.executableURL = NSBundle.mainBundle.executableURL;
    t.arguments = args;
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    // Apps started from Finder get a bare PATH, which hides git hooks' and credential helpers' tools.
    env[@"PATH"] = [@"/opt/homebrew/bin:/usr/local/bin:" stringByAppendingString:env[@"PATH"] ?: @"/usr/bin:/bin"];
    env[@"GIT_TERMINAL_PROMPT"] = @"0";
    env[@"GIT_EDITOR"] = @"true";
    t.environment = env;
    NSPipe *out = [NSPipe pipe];
    t.standardOutput = out;
    t.standardInput = NSFileHandle.fileHandleWithNullDevice;
    if (![t launchAndReturnError:nil]) { done(NSData.data); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSData *d = [out.fileHandleForReading readDataToEndOfFile];
        [t waitUntilExit];
        done(d);
    });
}

// Takes NUL-separated arguments. The first is not an argument but the kind of message the answer
// comes back as.
void bunkai_job(const uint8_t *text, size_t len) {
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    NSArray<NSString *> *args = [s componentsSeparatedByString:@"\0"];
    NSString *kind = [args[0] stringByAppendingString:@"\n"];
    run_self([args subarrayWithRange:NSMakeRange(1, args.count - 1)], ^(NSData *d) { post(kind, d); });
}

// Nothing scans while the window is hidden, so the menu does when it opens. Not through the app loop,
// which waits for as long as the menu is open.
static void renew_menu(void) {
    // The mouse opens it too, just by passing over the icon.
    if (NSProcessInfo.processInfo.systemUptime - menu_time < 60) return;
    menu_time = NSProcessInfo.processInfo.systemUptime;
    run_self(@[@"menu"], ^(NSData *d) {
        if (d.length) dispatch_async(dispatch_get_main_queue(), ^{ bunkai_menu(d.bytes, d.length); });
    });
}

// The window to put a sheet on.
static NSWindow *front_window(void) {
    NSWindow *win = nil;
    for (NSWindow *w in NSApp.windows) if (w.visible && w.canBecomeKeyWindow && !w.sheetParent) win = w;
    return win.attachedSheet ? nil : win;
}

// Answers `terminals` and the path of each on a line. macOS keeps no list of terminals, but they are
// the apps that say they run command-line programs.
void bunkai_terminals(void) {
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    NSMutableArray<NSURL *> *apps = [[ws URLsForApplicationsToOpenContentType:UTTypeUnixExecutable] mutableCopy];
    // Terminals that may not say so.
    for (NSString *known in @[@"com.superlogical.rex", @"dev.warp.Warp-Stable"]) {
        NSURL *u = [ws URLForApplicationWithBundleIdentifier:known];
        if (u && ![apps containsObject:u]) [apps addObject:u];
    }
    post(@"terminals\n", [[[apps valueForKey:@"path"] componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]);
}

// Lets the user point at an app for `terminal` or a folder for `root`; answers that word and the
// path, or nothing after a cancel.
void bunkai_pick(const uint8_t *text, size_t len) {
    NSString *kind = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    NSWindow *win = front_window();
    if (!win) return;
    NSOpenPanel *p = NSOpenPanel.openPanel;
    if ([kind isEqual:@"root"]) {
        p.canChooseDirectories = YES;
        p.canChooseFiles = NO;
        p.directoryURL = NSFileManager.defaultManager.homeDirectoryForCurrentUser;
        p.message = @"Choose a folder that has your git projects in it";
    } else {
        p.allowedContentTypes = @[UTTypeApplicationBundle];
        p.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
        p.message = @"Choose the app to open worktrees in";
    }
    p.prompt = @"Choose";
    [p beginSheetModalForWindow:win completionHandler:^(NSModalResponse r) {
        // `find` does not look behind a link.
        NSString *path = p.URL.URLByResolvingSymlinksInPath.path;
        if (r == NSModalResponseOK && path) post([kind stringByAppendingString:@"\n"], [path dataUsingEncoding:NSUTF8StringEncoding]);
    }];
}

static NSMutableDictionary<NSString *, NSArray<NSString *> *> *drafts;

// Asks for the title and description of a pull request, or the text of a comment when the title is
// empty; `ui` has no multi-line field. Takes NUL-separated heading, explanation, title, text, kind and
// then a job; answers with a `run` message: that job plus what was typed. The kind `note` is a comment
// that goes into the review, as job `pr-draft`, or out right away. `review` and `own` put a verdict
// before the text; for `own` there is nothing to choose.
void bunkai_ask_pr(const uint8_t *text, size_t len) {
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    NSArray<NSString *> *f = [s componentsSeparatedByString:@"\0"];
    NSWindow *win = front_window();
    if (f.count < 6 || !win) return;
    NSString *job = [[f subarrayWithRange:NSMakeRange(5, f.count - 5)] componentsJoinedByString:@"\0"];
    // What was typed comes back after a cancel or a failed push.
    if (!drafts) drafts = [NSMutableDictionary dictionary];
    NSArray<NSString *> *draft = drafts[job] ?: @[f[2], f[3]];
    BOOL note = [f[4] isEqual:@"note"], own = [f[4] isEqual:@"own"], review = own || [f[4] isEqual:@"review"], edit = [f[4] isEqual:@"edit"];

    NSTextField *title = [NSTextField textFieldWithString:draft[0]];
    title.frame = NSMakeRect(0, 158, 420, 24);
    title.accessibilityLabel = @"Title";
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 420, 126);
    scroll.borderType = NSBezelBorder;
    NSTextView *body = scroll.documentView;
    body.string = draft[1];
    body.delegate = tray;
    body.font = [NSFont systemFontOfSize:13];
    body.richText = NO;
    body.allowsUndo = YES;
    // These would change code and Markdown.
    body.automaticQuoteSubstitutionEnabled = body.automaticDashSubstitutionEnabled = NO;
    body.accessibilityLabel = @"Description";
    title.nextKeyView = body;
    BOOL comment = !f[2].length;
    NSTextField *l1 = [NSTextField labelWithString:@"Title"], *l2 = [NSTextField labelWithString:@"Description"];
    l1.frame = NSMakeRect(0, 184, 420, 16);
    l2.frame = NSMakeRect(0, 130, 420, 16);
    NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 420, 200)];
    if (comment) {
        scroll.frame = NSMakeRect(0, 0, 420, 200);
        body.accessibilityLabel = @"Comment";
        [form addSubview:scroll];
    } else for (NSView *v in @[l1, title, l2, scroll]) [form addSubview:v];

    NSSegmentedControl *verdict = [NSSegmentedControl segmentedControlWithLabels:@[@"Comment", @"Approve", @"Request changes"] trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
    verdict.selectedSegment = 0;
    verdict.accessibilityLabel = @"Verdict";
    id keys = nil;
    if (review) {
        scroll.frame = NSMakeRect(0, 0, 420, 166);
        verdict.frame = NSMakeRect(0, 174, 420, 26);
        verdict.segmentDistribution = NSSegmentDistributionFillEqually;
        for (int i = 1; i < 3; i++) [verdict setEnabled:!own forSegment:i];
        [form addSubview:verdict];
    }
    if (note || review) keys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        NSWindow *sheet = win.attachedSheet;
        NSString *c = e.charactersIgnoringModifiers.lowercaseString;
        NSEventModifierFlags held = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
        int step = [c isEqual:@"l"] ? 1 : [c isEqual:@"h"] ? 2 : 0;
        if (!sheet || held != (NSEventModifierFlagCommand | NSEventModifierFlagShift)) return e;
        // The buttons take ⌘⏎ with or without Shift, so the second meaning is told apart here.
        if (note && [c isEqual:@"\r"]) { [win endSheet:sheet returnCode:NSAlertThirdButtonReturn]; return nil; }
        if (!review || !step) return e;
        // The keys that go through tabs everywhere else.
        if (!own) verdict.selectedSegment = (verdict.selectedSegment + step) % 3;
        return nil;
    }];

    NSAlert *a = [NSAlert new];
    a.messageText = f[0];
    a.informativeText = f[1];
    a.accessoryView = form;
    // Not plain Return: that belongs to the description, and a PR is visible to others at once.
    NSButton *ok = [a addButtonWithTitle:review ? @"Submit review  ⌘⏎" : note ? @"Add to review  ⌘⏎" : edit ? @"Save  ⌘⏎" : comment ? @"Comment  ⌘⏎" : @"Create PR  ⌘⏎"];
    ok.keyEquivalent = @"\r";
    ok.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [a addButtonWithTitle:@"Cancel"].keyEquivalent = @"\033";
    if (note) [a addButtonWithTitle:@"Comment now  ⌘⇧⏎"];
    a.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    a.window.initialFirstResponder = comment ? body : title;
    [a beginSheetModalForWindow:win completionHandler:^(NSModalResponse r) {
        if (keys) [NSEvent removeMonitor:keys];
        NSString *name = [[title.stringValue componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
        name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        // An emptied title goes back to the suggested one.
        if (!name.length) name = f[2];
        // Text left as it was is no draft; kept, it would hide what changes on GitHub later.
        drafts[job] = [name isEqual:f[2]] && [body.string isEqual:f[3]] ? nil : @[name, body.string.copy];
        BOOL later = note && r == NSAlertFirstButtonReturn;
        if (r != NSAlertFirstButtonReturn && !(note && r == NSAlertThirdButtonReturn)) return;
        NSString *typed = [body.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        // Emptying a comment of the review takes it out; approving needs no words, nor does a description.
        if (comment && !typed.length && !review && !edit && !(later && f[3].length)) return;
        NSString *to = later ? [@"pr-draft" stringByAppendingString:[job substringFromIndex:@"pr-note".length]] : job;
        NSString *run = [review ? @[job, @[@"COMMENT", @"APPROVE", @"REQUEST_CHANGES"][verdict.selectedSegment], body.string] : comment ? @[to, body.string] : @[job, name, body.string] componentsJoinedByString:@"\0"];
        post(@"run\n", [run dataUsingEncoding:NSUTF8StringEncoding]);
    }];
}

// Drops the draft of a job that went through, or the next comment would start with this one's text.
void bunkai_forget(const uint8_t *text, size_t len) {
    [drafts removeObjectForKey:[[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding]];
}

// Draws a stored avatar as 64 by 64 RGBA pixels; 0 when there is none.
int32_t bunkai_face_pixels(const uint8_t *path, size_t len, uint8_t *rgba, size_t cap) {
    if (cap < 64 * 64 * 4) return 0;
    NSData *d = [NSData dataWithContentsOfFile:[[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding]];
    CGImageSourceRef src = d ? CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL) : NULL;
    CGImageRef img = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
    if (src) CFRelease(src);
    if (!img) return 0;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(rgba, 64, 64, 8, 64 * 4, rgb, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (c) {
        // Some avatars are see-through; GitHub shows them on white.
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, CGRectMake(0, 0, 64, 64));
        CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
        CGContextDrawImage(c, CGRectMake(0, 0, 64, 64), img);
        CGContextRelease(c);
    }
    CGImageRelease(img);
    return c != NULL;
}

// Downloads an avatar to a file: NUL-separated login, address and path. Answers `face` and the
// login, but only when it is an image; otherwise the initials stay.
void bunkai_face_get(const uint8_t *text, size_t len) {
    NSArray<NSString *> *f = [[[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\0"];
    NSURL *url = f.count == 3 ? [NSURL URLWithString:f[1]] : nil;
    if (!url) return;
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        (void)r; (void)e;
        CGImageSourceRef src = d ? CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL) : NULL;
        BOOL ok = src && CGImageSourceGetCount(src) > 0;
        if (src) CFRelease(src);
        if (ok && [d writeToFile:f[2] atomically:YES]) post(@"face\n", [f[0] dataUsingEncoding:NSUTF8StringEncoding]);
    }] resume];
}

// The path of a file that comes with the app. Answers its length, 0 when it does not fit.
static NSString *resource(NSString *name) { return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:name]; }
uint64_t bunkai_resource(const uint8_t *name, size_t len, uint8_t *path, size_t cap) {
    NSData *d = [resource([[NSString alloc] initWithBytes:name length:len encoding:NSUTF8StringEncoding]) dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || d.length > cap) return 0;
    [d getBytes:path length:d.length];
    return d.length;
}

static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p) { return be16(p) << 16 | be16(p + 2); }

// The color that Geist Mono Highlight gives a glyph on a dark background, 0 for the usual one.
static uint32_t glyph_color(const uint8_t *colr, const uint8_t *cpal, CGGlyph g) {
    const uint8_t *base = colr + be32(colr + 4), *layers = colr + be32(colr + 8);
    const uint8_t *colors = cpal + be32(cpal + 8) + 4 * be16(cpal + 12 + 2);
    int lo = 0, hi = (int)be16(colr + 2) - 1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        const uint8_t *b = base + 6 * mid;
        if (be16(b) < g) lo = mid + 1;
        else if (be16(b) > g) hi = mid - 1;
        else {
            uint32_t entry = be16(layers + 4 * be16(b + 2) + 2);
            if (entry == 0xffff) return 0;
            const uint8_t *c = colors + 4 * entry;
            return (uint32_t)c[2] << 16 | (uint32_t)c[1] << 8 | c[0];
        }
    }
    return 0;
}

// The line in pieces of one color: `bytes color` pairs, all separated by spaces.
static NSString *paint_line(NSString *s, CTFontRef font, const uint8_t *colr, const uint8_t *cpal) {
    NSUInteger n = s.length;
    // The time grows with the length, and nobody reads the colors of generated code.
    if (!n || n > 300) return @"";
    uint32_t color[300] = { 0 };
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: (__bridge NSFont *)font }];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)a);
    if (!line) return @"";
    for (id r in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)r;
        // Letters the font lacks come from another one, whose glyph numbers mean nothing here.
        CTFontRef used = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
        if (!used || !CFEqual(used, font)) continue;
        CFIndex count = CTRunGetGlyphCount(run);
        for (CFIndex k = 0; k < count; k++) {
            CGGlyph g;
            CFIndex at;
            CTRunGetGlyphs(run, CFRangeMake(k, 1), &g);
            CTRunGetStringIndices(run, CFRangeMake(k, 1), &at);
            if (at >= 0 && at < (CFIndex)n) color[at] = glyph_color(colr, cpal, g);
        }
    }
    CFRelease(line);
    NSMutableString *out = [NSMutableString string];
    uint32_t now = 0, bytes = 0;
    for (NSUInteger k = 0; k < n; k++) {
        unichar c = [s characterAtIndex:k];
        // A space takes the color before it, which makes for fewer pieces.
        // Nor may a piece begin halfway a letter that takes two units.
        if (c != ' ' && !(c >= 0xdc00 && c < 0xe000) && color[k] != now) {
            if (bytes) [out appendFormat:@"%u %u ", bytes, now];
            now = color[k];
            bytes = 0;
        }
        bytes += c < 0x80 ? 1 : c < 0x800 || (c >= 0xd800 && c < 0xe000) ? 2 : 3;
    }
    [out appendFormat:@"%u %u", bytes, now];
    return out;
}

// Finds the colors of code: takes a number, NUL and the lines. They come back in parts, as `paint`,
// the number, the first line's place and then a line for each. A newer call ends an older one.
void bunkai_paint(const uint8_t *text, size_t len) {
    static _Atomic int newest;
    static dispatch_queue_t queue;
    enum { THREADS = 8, PART = 24 };
    static CTFontRef fonts[THREADS];
    static NSData *colr, *cpal;
    if (!queue) queue = dispatch_queue_create("bunkai.paint", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_USER_INITIATED, 0));
    int mine = ++newest;
    NSString *all = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    NSRange cut = [all rangeOfString:@"\0"];
    if (!all || cut.location == NSNotFound) return;
    NSString *number = [all substringToIndex:cut.location];
    dispatch_async(queue, ^{
        if (mine != newest) return;
        if (!fonts[0]) {
            // Threads that share a font wait for each other, so each gets its own from the file.
            NSURL *url = [NSURL fileURLWithPath:resource(@"GeistMonoHighlight.ttf")];
            for (int t = 0; t < THREADS; t++) {
                CGDataProviderRef p = CGDataProviderCreateWithURL((__bridge CFURLRef)url);
                CGFontRef g = p ? CGFontCreateWithDataProvider(p) : NULL;
                if (g) fonts[t] = CTFontCreateWithGraphicsFont(g, 12, NULL, NULL);
                if (g) CGFontRelease(g);
                if (p) CGDataProviderRelease(p);
                if (!fonts[t]) { fonts[0] = NULL; return; }
            }
            colr = (__bridge_transfer NSData *)CTFontCopyTable(fonts[0], kCTFontTableCOLR, 0);
            cpal = (__bridge_transfer NSData *)CTFontCopyTable(fonts[0], kCTFontTableCPAL, 0);
        }
        if (!colr || !cpal) return;
        NSArray<NSString *> *lines = [[all substringFromIndex:cut.location + 1] componentsSeparatedByString:@"\n"];
        __block _Atomic NSUInteger next = 0;
        dispatch_apply(THREADS, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t t) {
            NSUInteger from;
            while (mine == newest && (from = atomic_fetch_add(&next, PART)) < lines.count) @autoreleasepool {
                NSMutableString *out = [NSMutableString stringWithFormat:@"%@\n%lu", number, (unsigned long)from];
                for (NSUInteger k = from; k < MIN(from + PART, lines.count); k++) [out appendFormat:@"\n%@", paint_line(lines[k], fonts[t], colr.bytes, cpal.bytes)];
                post(@"paint\n", [out dataUsingEncoding:NSUTF8StringEncoding]);
            }
        });
    });
}

// Length of the next message; 0 when there is none (and the pipe is drained).
uint64_t bunkai_next_len(void) {
    char sink[64];
    @synchronized (inbox) {
        if (inbox.count) return inbox[0].length;
        while (read(wake[0], sink, sizeof sink) > 0) {}
        return 0;
    }
}

uint64_t bunkai_next(uint8_t *buf, size_t cap) {
    @synchronized (inbox) {
        NSUInteger n = MIN(inbox[0].length, cap);
        [inbox[0] getBytes:buf length:n];
        [inbox removeObjectAtIndex:0];
        return n;
    }
}

void bunkai_copy(const uint8_t *text, size_t len) {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding]
                                      forType:NSPasteboardTypeString];
}

// `ui` keeps showing what the mouse was over until it moves again, also when the keyboard took over.
// This is what it does when the mouse leaves.
void bunkai_unhover(void) {
    NSEvent *e = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    [front_window().firstResponder mouseExited:e];
}

// Hiding the app, not just its window, gives the keyboard back to whatever was in front before.
void bunkai_hide(void) {
    // Frames still on their way to the screen get stuck once it hides, and the next one then waits a
    // second for them, and the hotkey with it.
    // shortcut: a fixed wait for about three frames at 60 Hz, wait for the frames once `ui` can tell.
    usleep(50000);
    [NSApp hide:nil];
}

void bunkai_front(void) {
    [NSApp unhide:nil];
    [NSApp activateIgnoringOtherApps:YES];
    for (NSWindow *w in NSApp.windows) if (w.visible && w.canBecomeKeyWindow && !w.attachedSheet) [w makeKeyAndOrderFront:nil];
}
