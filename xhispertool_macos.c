/*
 * xhispertool - macOS backend
 *
 * Posts synthetic keyboard events through CoreGraphics (Quartz Event
 * Services). Unlike Linux, no daemon is needed: every invocation posts its
 * events directly. Text is typed as Unicode, so it works with any keyboard
 * layout and needs neither the clipboard nor an input switch key.
 *
 * The app that launches xhisper (Terminal, skhd, Hammerspoon, ...) needs the
 * Accessibility permission: System Settings > Privacy & Security >
 * Accessibility. Without it, macOS silently drops the events.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <libgen.h>
#include <ApplicationServices/ApplicationServices.h>

// Virtual key codes (HIToolbox/Events.h, kVK_*)
#define VK_RETURN       36
#define VK_TAB          48
#define VK_DELETE       51  // Backspace
#define VK_COMMAND      55
#define VK_SHIFT        56
#define VK_OPTION       58
#define VK_CONTROL      59
#define VK_RIGHTSHIFT   60
#define VK_RIGHTOPTION  61
#define VK_RIGHTCONTROL 62
#define VK_V            9

#define KEY_DOWN_DELAY_US 6000
#define KEY_UP_DELAY_US   2000

static CGEventSourceRef src = NULL;

static void post(CGEventRef ev) {
    CGEventPost(kCGHIDEventTap, ev);
    CFRelease(ev);
}

// Press and release a key. Flags are set explicitly so modifiers the user
// still holds from the hotkey (e.g. cmd) don't turn text into shortcuts.
static void tap_key(CGKeyCode key, CGEventFlags flags) {
    CGEventRef down = CGEventCreateKeyboardEvent(src, key, true);
    CGEventSetFlags(down, flags);
    post(down);
    usleep(KEY_DOWN_DELAY_US);

    CGEventRef up = CGEventCreateKeyboardEvent(src, key, false);
    CGEventSetFlags(up, flags);
    post(up);
    usleep(KEY_UP_DELAY_US);
}

// Tap a modifier key on its own (used as input switch key).
static void tap_modifier(CGKeyCode key, CGEventFlags flag) {
    CGEventRef down = CGEventCreateKeyboardEvent(src, key, true);
    CGEventSetType(down, kCGEventFlagsChanged);
    CGEventSetFlags(down, flag);
    post(down);
    usleep(KEY_DOWN_DELAY_US);

    CGEventRef up = CGEventCreateKeyboardEvent(src, key, false);
    CGEventSetType(up, kCGEventFlagsChanged);
    CGEventSetFlags(up, 0);
    post(up);
    usleep(KEY_UP_DELAY_US);
}

static void type_unichars(const UniChar *chars, CFIndex len) {
    if (len == 1 && chars[0] == '\n') { tap_key(VK_RETURN, 0); return; }
    if (len == 1 && chars[0] == '\t') { tap_key(VK_TAB, 0); return; }

    CGEventRef down = CGEventCreateKeyboardEvent(src, 0, true);
    CGEventSetFlags(down, 0);
    CGEventKeyboardSetUnicodeString(down, (UniCharCount)len, chars);
    post(down);
    usleep(KEY_DOWN_DELAY_US);

    CGEventRef up = CGEventCreateKeyboardEvent(src, 0, false);
    CGEventSetFlags(up, 0);
    CGEventKeyboardSetUnicodeString(up, (UniCharCount)len, chars);
    post(up);
    usleep(KEY_UP_DELAY_US);
}

// Type a UTF-8 string, one user-perceived character (composed sequence,
// e.g. emoji or letter + combining accent) per key event.
static int type_string(const char *utf8) {
    CFStringRef str = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!str) {
        fprintf(stderr, "Error: input is not valid UTF-8\n");
        return 1;
    }

    CFIndex len = CFStringGetLength(str);
    CFIndex i = 0;
    while (i < len) {
        CFRange r = CFStringGetRangeOfComposedCharactersAtIndex(str, i);
        UniChar buf[32];
        // Very long sequences (unlikely) are split into chunks
        CFIndex n = r.length < 32 ? r.length : 32;
        CFStringGetCharacters(str, CFRangeMake(r.location, n), buf);
        type_unichars(buf, n);
        i = r.location + n;
    }

    CFRelease(str);
    return 0;
}

// Wait until the hotkey's modifiers are released (max 3s), otherwise typed
// characters combine with them and trigger shortcuts
static int wait_modifiers(void) {
    const CGEventFlags mods = kCGEventFlagMaskShift | kCGEventFlagMaskControl |
                              kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
    for (int i = 0; i < 150; i++) {
        if (!(CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & mods))
            return 0;
        usleep(20000);
    }
    return 1;
}

static void check_accessibility(void) {
    if (!AXIsProcessTrusted()) {
        fprintf(stderr,
            "Warning: no Accessibility permission, key events will be ignored.\n"
            "Grant it to the app launching xhisper (Terminal, skhd, Hammerspoon, ...)\n"
            "in System Settings > Privacy & Security > Accessibility.\n");
    }
}

static void show_usage(void) {
    fprintf(stderr,
        "Usage (macOS):\n"
        "  xhispertool typestr <text>   - Type a UTF-8 string (any characters)\n"
        "  xhispertool type <char>      - Type a single character\n"
        "  xhispertool backspace [n]    - Press backspace (n times)\n"
        "  xhispertool paste            - Paste from clipboard (Cmd+V)\n"
        "  xhispertool wait-modifiers   - Wait until no modifier key is held (max 3s)\n"
        "\n"
        "Input switching keys:\n"
        "  xhispertool leftalt|rightalt|leftctrl|rightctrl|leftshift|rightshift|super\n"
        "\n"
        "No daemon is needed on macOS.\n"
    );
}

int main(int argc, char *argv[]) {
    char *prog = basename(argv[0]);
    if (strcmp(prog, "xhispertoold") == 0 ||
        (argc > 1 && strcmp(argv[1], "--daemon") == 0)) {
        fprintf(stderr, "xhispertoold: not needed on macOS, exiting\n");
        return 0;
    }

    if (argc < 2) {
        show_usage();
        return 1;
    }

    const char *cmd = argv[1];
    if (strcmp(cmd, "wait-modifiers") == 0) {
        return wait_modifiers();
    }

    check_accessibility();
    src = CGEventSourceCreate(kCGEventSourceStatePrivate);

    int rc = 0;
    if (strcmp(cmd, "typestr") == 0 || strcmp(cmd, "type") == 0) {
        if (argc != 3) {
            fprintf(stderr, "Error: '%s' requires exactly one argument\n", cmd);
            show_usage();
            rc = 1;
        } else {
            rc = type_string(argv[2]);
        }
    } else if (strcmp(cmd, "backspace") == 0) {
        int n = argc > 2 ? atoi(argv[2]) : 1;
        for (int i = 0; i < n; i++) tap_key(VK_DELETE, 0);
    } else if (strcmp(cmd, "paste") == 0) {
        tap_key(VK_V, kCGEventFlagMaskCommand);
    } else if (strcmp(cmd, "leftalt") == 0) {
        tap_modifier(VK_OPTION, kCGEventFlagMaskAlternate);
    } else if (strcmp(cmd, "rightalt") == 0) {
        tap_modifier(VK_RIGHTOPTION, kCGEventFlagMaskAlternate);
    } else if (strcmp(cmd, "leftctrl") == 0) {
        tap_modifier(VK_CONTROL, kCGEventFlagMaskControl);
    } else if (strcmp(cmd, "rightctrl") == 0) {
        tap_modifier(VK_RIGHTCONTROL, kCGEventFlagMaskControl);
    } else if (strcmp(cmd, "leftshift") == 0) {
        tap_modifier(VK_SHIFT, kCGEventFlagMaskShift);
    } else if (strcmp(cmd, "rightshift") == 0) {
        tap_modifier(VK_RIGHTSHIFT, kCGEventFlagMaskShift);
    } else if (strcmp(cmd, "super") == 0) {
        tap_modifier(VK_COMMAND, kCGEventFlagMaskCommand);
    } else {
        fprintf(stderr, "Error: Unknown command '%s'\n", cmd);
        show_usage();
        rc = 1;
    }

    if (src) CFRelease(src);
    return rc;
}
