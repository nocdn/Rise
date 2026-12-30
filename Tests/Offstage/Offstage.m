// Lets the tests show, click and photograph Rise's real windows while someone's using the Mac,
// without any of them coming up on the screen or taking the keyboard. Linked into the unit tests and
// the live checks, it starts on its own, before main:
//
// - Every window sits under the desktop picture, where it draws as usual and can be photographed by
//   its number, but is never seen or clicked.
// - The app can't become active, has no Dock icon, and leaves the app in front alone. It's told it
//   is active, and that the window it last made key is key, as it would be in front.
// - Pop-up menus don't open, as they would over everything, and take the keyboard: the log says so.
//   Nor does native full screen, which would take the whole screen away.
// - What's dragged out of a window goes on the drag pasteboard, and the drag ends there, with no
//   picture of it on the screen.
// - No other app opens, be it Finder, System Settings or the one a file or link is for: the log says
//   which would have. Nor does macOS ask whether the app may show notifications; it's refused them,
//   unless macOS already has an answer.
// - macOS doesn't slow it down for being out of sight.
//
// RISE_ONSCREEN=1 turns all of it off, for what can only be tested in front. Ask first.
#import "include/Offstage.h"
#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

static BOOL on, active;
static __weak NSWindow *toldKey, *toldMain;
static id<NSObject> awake;

BOOL OffstageIsOn(void) { return on; }

/// Under the desktop picture, which is just below the desktop's own level.
static NSInteger UnderDesktop(void) { return CGWindowLevelForKey(kCGMinimumWindowLevelKey); }

static IMP Replace(Class class, SEL selector, id block) {
    Method method = class_getInstanceMethod(class, selector);
    if (!method) { fprintf(stderr, "Offstage: no %s\n", sel_getName(selector)); return NULL; }
    IMP original = method_getImplementation(method), replacement = imp_implementationWithBlock(block);
    // Where the method is a superclass's, only this class's changes.
    if (!class_addMethod(class, selector, replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
    return original;
}

#pragma mark Levels

static void (*setLevel)(id, SEL, NSInteger);

static void Sink(NSWindow *window) {
    // Its level stays the real one: AppKit asks the window for it each time it puts it on screen.
    if (window.level != UnderDesktop()) setLevel(window, @selector(setLevel:), UnderDesktop());
}

#pragma mark The key window

static void MakeMain(NSWindow *window) {
    NSWindow *old = toldMain;
    if (window == old) return;
    toldMain = window;
    [old resignMainWindow]; [window becomeMainWindow];
}
static void MakeKey(NSWindow *window) {
    NSWindow *old = toldKey;
    if (window == old || (window && !window.canBecomeKeyWindow)) return;
    toldKey = window;
    [old resignKeyWindow]; [window becomeKeyWindow];
    if (window.canBecomeMainWindow) MakeMain(window);
}
/// With the key window gone, the next in front is, as AppKit has it.
static void Left(NSWindow *window) {
    if (window == toldMain) MakeMain(nil);
    if (window != toldKey) return;
    for (NSWindow *next in NSApp.orderedWindows) {
        if (next != window && next.isVisible && next.canBecomeKeyWindow) { MakeKey(next); return; }
    }
    MakeKey(nil);
}

static void Windows(void) {
    Class window = NSWindow.class;
    setLevel = (void *)Replace(window, @selector(setLevel:), ^(NSWindow *self, NSInteger level) {
        Sink(self);
    });
    // Sunk before it's ever shown, by whichever way it's shown.
    __block void (*order)(id, SEL, NSWindowOrderingMode, NSInteger);
    order = (void *)Replace(window, @selector(orderWindow:relativeTo:), ^(NSWindow *self, NSWindowOrderingMode mode, NSInteger other) {
        Sink(self); order(self, @selector(orderWindow:relativeTo:), mode, other);
        if (mode == NSWindowOut) Left(self);
    });
    for (NSString *name in @[@"orderFront:", @"orderBack:", @"orderOut:"]) {
        SEL selector = NSSelectorFromString(name);
        BOOL leaves = [name isEqual:@"orderOut:"];
        __block void (*original)(id, SEL, id);
        original = (void *)Replace(window, selector, ^(NSWindow *self, id sender) {
            Sink(self); original(self, selector, sender);
            if (leaves) Left(self);
        });
    }
    __block void (*regardless)(id, SEL);
    regardless = (void *)Replace(window, @selector(orderFrontRegardless), ^(NSWindow *self) {
        Sink(self); regardless(self, @selector(orderFrontRegardless));
    });
    __block void (*close)(id, SEL);
    close = (void *)Replace(window, @selector(close), ^(NSWindow *self) { close(self, @selector(close)); Left(self); });

    // Never the real ones: a panel that doesn't activate its app can still take the keyboard.
    Replace(window, @selector(makeKeyAndOrderFront:), ^(NSWindow *self, id sender) { [self orderFront:sender]; MakeKey(self); });
    Replace(window, @selector(makeKeyWindow), ^(NSWindow *self) { MakeKey(self); });
    Replace(window, @selector(makeMainWindow), ^(NSWindow *self) { MakeMain(self); });
    // AppKit asks the underscored ones whether a click is only the one that brings the window to the front.
    for (NSString *name in @[@"isKeyWindow", @"_isKeyWindow", @"_isKeyWindowIgnoringFocus"]) {
        Replace(window, NSSelectorFromString(name), ^BOOL(NSWindow *self) { return active && self == toldKey; });
    }
    Replace(window, @selector(isMainWindow), ^BOOL(NSWindow *self) { return active && self == toldMain; });
    // Covered by the desktop picture, it's told it can be seen, or it and its pages would stop drawing.
    Replace(window, @selector(occlusionState), ^NSWindowOcclusionState(NSWindow *self) { return self.isVisible ? NSWindowOcclusionStateVisible : 0; });
    Replace(window, @selector(toggleFullScreen:), ^(NSWindow *self, id sender) {
        fprintf(stderr, "Offstage: native full screen needs the screen (RISE_ONSCREEN=1); left out\n");
    });
}

#pragma mark The app

static void Activate(void) {
    if (active) return;
    active = YES;
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
}
static void App(void) {
    Class app = NSApplication.class;
    __block BOOL (*policy)(id, SEL, NSApplicationActivationPolicy);
    policy = (void *)Replace(app, @selector(setActivationPolicy:), ^BOOL(NSApplication *self, NSApplicationActivationPolicy wanted) {
        // macOS won't bring one of these to the front, whatever it calls.
        return policy(self, @selector(setActivationPolicy:), NSApplicationActivationPolicyProhibited);
    });
    Replace(app, @selector(activateIgnoringOtherApps:), ^(NSApplication *self, BOOL ignoring) { Activate(); });
    if (@available(macOS 14, *)) Replace(app, @selector(activate), ^(NSApplication *self) { Activate(); });
    Replace(app, @selector(isActive), ^BOOL(NSApplication *self) { return active; });
    // AppKit asks its own _keyWindow where to send a key that's pressed.
    for (NSString *name in @[@"keyWindow", @"_keyWindow"]) {
        Replace(app, NSSelectorFromString(name), ^NSWindow *(NSApplication *self) { return active ? toldKey : nil; });
    }
    Replace(app, @selector(mainWindow), ^NSWindow *(NSApplication *self) { return active ? toldMain : nil; });
    Replace(NSRunningApplication.class, @selector(activateWithOptions:), ^BOOL(NSRunningApplication *self, NSApplicationActivationOptions options) { return NO; });
}

static void Drags(void) {
    Replace(NSView.class, @selector(beginDraggingSessionWithItems:event:source:), ^NSDraggingSession *(NSView *self, NSArray<NSDraggingItem *> *items, NSEvent *event, id<NSDraggingSource> source) {
        NSPasteboard *pasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
        [pasteboard clearContents]; [pasteboard writeObjects:[items valueForKey:@"item"]];
        NSDraggingSession *session = [NSDraggingSession new];
        NSPoint end = [self.window convertPointToScreen:event.locationInWindow];
        // Chromium insists on hearing a drag begin before it hears it end.
        if ([source respondsToSelector:@selector(draggingSession:willBeginAtPoint:)]) [source draggingSession:session willBeginAtPoint:end];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/2), dispatch_get_main_queue(), ^{
            if ([source respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)]) [source draggingSession:session endedAtPoint:end operation:NSDragOperationNone];
        });
        return session;
    });
}

static void Menus(void) {
    // Pop-up buttons', and a page's own lists, which Chromium shows as one.
    Replace(NSPopUpButtonCell.class, @selector(performClickWithFrame:inView:), ^(NSPopUpButtonCell *self, NSRect frame, NSView *view) {
        fprintf(stderr, "Offstage: a list would open here: %s\n", [self.itemTitles componentsJoinedByString:@", "].UTF8String);
    });
    Replace(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), ^BOOL(NSMenu *self, NSMenuItem *item, NSPoint point, NSView *view) {
        fprintf(stderr, "Offstage: a menu would open here: %s\n", [[self.itemArray valueForKey:@"title"] componentsJoinedByString:@", "].UTF8String);
        return NO;
    });
    Replace(object_getClass(NSMenu.class), @selector(popUpContextMenu:withEvent:forView:), ^(Class self, NSMenu *menu, NSEvent *event, NSView *view) {
        fprintf(stderr, "Offstage: a menu would open here: %s\n", [[menu.itemArray valueForKey:@"title"] componentsJoinedByString:@", "].UTF8String);
    });
}

#pragma mark Other apps

static void WouldOpen(id what) { fprintf(stderr, "Offstage: would open here: %s\n", [what description].UTF8String); }
typedef void (^Opened)(NSRunningApplication *, NSError *);
static void Finish(Opened opened) {
    if (!opened) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ opened(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]); });
}
static void OtherApps(void) {
    Class workspace = NSWorkspace.class;
    // As if it had, since nothing went wrong.
    Replace(workspace, @selector(openURL:), ^BOOL(NSWorkspace *self, NSURL *url) { WouldOpen(url); return YES; });
    Replace(workspace, @selector(openURL:configuration:completionHandler:), ^(NSWorkspace *self, NSURL *url, NSWorkspaceOpenConfiguration *how, Opened opened) {
        WouldOpen(url); Finish(opened);
    });
    Replace(workspace, @selector(openURLs:withApplicationAtURL:configuration:completionHandler:), ^(NSWorkspace *self, NSArray<NSURL *> *urls, NSURL *app, NSWorkspaceOpenConfiguration *how, Opened opened) {
        WouldOpen([NSString stringWithFormat:@"%@ with %@", [urls componentsJoinedByString:@", "], app]); Finish(opened);
    });
    Replace(workspace, @selector(openApplicationAtURL:configuration:completionHandler:), ^(NSWorkspace *self, NSURL *app, NSWorkspaceOpenConfiguration *how, Opened opened) {
        WouldOpen(app); Finish(opened);
    });
    Replace(workspace, @selector(activateFileViewerSelectingURLs:), ^(NSWorkspace *self, NSArray<NSURL *> *urls) { WouldOpen(urls); });
    Replace(workspace, @selector(selectFile:inFileViewerRootedAtPath:), ^BOOL(NSWorkspace *self, NSString *file, NSString *root) { WouldOpen(file ?: root); return YES; });
    // Asked only where macOS has no answer yet, so it would come up on the screen.
    Replace(UNUserNotificationCenter.class, @selector(requestAuthorizationWithOptions:completionHandler:), ^(UNUserNotificationCenter *self, UNAuthorizationOptions options, void (^answered)(BOOL, NSError *)) {
        [self getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
            if (settings.authorizationStatus == UNAuthorizationStatusNotDetermined) fprintf(stderr, "Offstage: macOS would ask here whether it may show notifications\n");
            if (answered) answered(settings.authorizationStatus == UNAuthorizationStatusAuthorized, nil);
        }];
    });
}

__attribute__((constructor)) static void Start(void) {
    if ([NSProcessInfo.processInfo.environment[@"RISE_ONSCREEN"] isEqual:@"1"]) return;
    on = YES;
    // Before there's an app, so it has no Dock icon even as it starts. Not LSUIElement in its Info.plist,
    // by which Chromium takes a process for one of its helpers.
    ProcessSerialNumber this = {0, kCurrentProcess};
    TransformProcessType(&this, kProcessTransformToBackgroundApplication);
    Windows(); App(); Menus(); Drags(); OtherApps();
    awake = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep|NSActivityLatencyCritical reason:@"Rise's tests"];
}
