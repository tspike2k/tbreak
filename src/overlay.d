/*
Authors:   tspike (github.com/tspike2k)
Copyright: Copyright (c) 2025
License:   Boost Software License 1.0 (https://www.boost.org/LICENSE_1_0.txt)
*/

// To compile:
// dmd -g -i -Isrc -I/usr/include/ src/overlay.d

/+
TODO:
- Rendering text
- Text input fields
- System tray icon for opening configuration window. This window will let you configure the frequency and length of the break time.
- Countdown timer during breaks
+/

pragma(lib, "X11");

import X11.Xlib;
import X11.Xutil;

enum Atom XA_CARDINAL = 6; // NOTE: dmd can't seem to get these type when you import X11.Xatom.

import core.stdc.stdlib : malloc;
import core.stdc.string : memcpy, memset;

__gshared XImage* g_backbuffer;
__gshared Atom    g_atom_NET_WORKAREA;

struct Bounds{
    int x, y, w, h;
}

XImage* get_backbuffer(Display* display, Window window, uint width, uint height){
    if(g_backbuffer){
        if(g_backbuffer.width == width && g_backbuffer.height == height){
            return g_backbuffer;
        }
        else{
            XDestroyImage(g_backbuffer);
        }
    }

    uint* backbuffer_pixels = cast(uint*)malloc(width*height*uint.sizeof);

    XWindowAttributes attributes = void;
    XGetWindowAttributes(display, window, &attributes);

    // TODO: Error handling
    g_backbuffer = XCreateImage(display, attributes.visual,
        attributes.depth, ZPixmap, 0, cast(char*)backbuffer_pixels,
        width, height, 32, 0);
    assert(g_backbuffer);
    return g_backbuffer;
}

void blit_to_backbuffer(XImage* backbuffer, uint* pixels, int width, int height, int offset_x, int offset_y){
    // TODO: Implement offsetting the blit!
    assert(offset_x == 0);
    assert(offset_y == 0);

    uint* dest = cast(uint*)backbuffer.data;
    //memset(dest, 0, backbuffer.width*backbuffer.height*uint.sizeof);

    assert(width  == backbuffer.width);
    assert(height == backbuffer.height);
    memcpy(dest, pixels, width*height*uint.sizeof);
}

void flip_backbuffer(XImage *backbuffer, Display* display, Window window, GC gc){
    // NOTE: Backbuffer probably needs to be the same size as the window.
    // TODO: Assert this is true!
    XPutImage(
        display, window, gc, backbuffer,
        0, 0, 0, 0, backbuffer.width, backbuffer.height
    );
}

bool get_screen_work_area(Display* display, Window root_window, Bounds* bounds){
    if(g_atom_NET_WORKAREA != None){
        int format = void;
        ubyte* data = void;
        ulong bytes_remaining, count, type = void;
        bool found_property = XGetWindowProperty(
            display, root_window, g_atom_NET_WORKAREA, 0L, cast(long)4, False,
            XA_CARDINAL, &type, &format, &count, &bytes_remaining, &data
        ) == Success;

        scope(exit) if(data) XFree(data);

        if(found_property && data && type == XA_CARDINAL && format == long.sizeof*4 && count == 4){
            long* props = cast(long*)data;
            bounds.x = cast(int)props[0];
            bounds.y = cast(int)props[1];
            bounds.w = cast(int)props[2];
            bounds.h = cast(int)props[3];

            return true;
        }

        import std.stdio;
        writeln("Failed to get work area.");
    }

    // Fall back to using the entire screen dimensions. Not ideal, as this could cover the
    // desktop panel, but what can you do? If this fails, we'll just throw in the towel.
    XWindowAttributes attributes = void;
    if(XGetWindowAttributes(display, root_window, &attributes)){
        bounds.x = attributes.x;
        bounds.y = attributes.y;
        bounds.w = attributes.width;
        bounds.h = attributes.height;
        return true;
    }

    return false;
}

void main(){
    auto display = XOpenDisplay(null);
    if(!display){
        assert(0);
    }

    // Get Atoms
    g_atom_NET_WORKAREA = XInternAtom(display, "_NET_WORKAREA", False);

    int screen = DefaultScreen(display);
    auto root_window = RootWindow(display, screen);
    Bounds work_area = void;
    if(!get_screen_work_area(display, root_window, &work_area)){
        assert(0);
    }

    uint window_w = work_area.w;
    uint window_h = work_area.h / 4;
    uint window_x = 0;
    uint window_y = work_area.x + work_area.h - window_h;

    uint* pixels = cast(uint*)malloc(window_w*window_h*uint.sizeof);
    foreach(ref pixel; pixels[0 .. window_w*window_h]){
        pixel = 0xff0066ff;
    }

    auto window = XCreateSimpleWindow(display, root_window, window_x, window_y, window_w, window_h, 0, 0, 0);
    if(!window){
        assert(0);
    }

    ulong attributes_mask = CWEventMask|CWBackPixel|CWBitGravity|CWBackPixmap|CWOverrideRedirect;
    XSetWindowAttributes attributes;
    attributes.event_mask = FocusChangeMask| ExposureMask | StructureNotifyMask
        | KeyPressMask | KeyReleaseMask | ButtonPressMask | ButtonReleaseMask
        | PointerMotionMask;
    attributes.background_pixmap = None; // TODO: Background pixmap? Does this mean we can make a framebuffer here?
    attributes.bit_gravity = StaticGravity;
    attributes.override_redirect = True;
    XChangeWindowAttributes(display, window, attributes_mask, &attributes);

    GC gc = DefaultGC(display, DefaultScreen(display));

    XMapWindow(display, window);
    XFlush(display);

    auto backbuffer = get_backbuffer(display, window, window_w, window_h);
    blit_to_backbuffer(backbuffer, pixels, window_w, window_h, 0, 0);
    flip_backbuffer(backbuffer, display, window, gc);



    bool running = true;
    while(running){
        XEvent evt = void;
        while(XEventsQueued(display, QueuedAlready)){
            XNextEvent(display, &evt);
            switch(evt.type){
                default: break;

                case ButtonPress:{


                    running = false;
                } break;
            }
        }
        XFlush(display);
    }

    XUnmapWindow(display, window);
    XDestroyWindow(display, window);
    XCloseDisplay(display);
}
