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
- System tray icon for opening configuration window. This window will let you configure the
  frequency and length of the break time.
- Countdown timer during breaks
- Simplify backbuffer blitting.
+/

pragma(lib, "X11");

import core.stdc.math : fmodf;
import std.stdio;
import X11.Xlib;
import X11.Xutil;

enum Atom XA_CARDINAL = 6; // NOTE: dmd can't seem to get this type when you import X11.Xatom.

import core.stdc.stdlib : malloc;
import core.stdc.string : memcpy, memset;

__gshared XImage* g_backbuffer;
__gshared Atom    g_atom_NET_WORKAREA;

struct Bounds{
    int x, y, w, h;
}

T min(T)(T a, T b){
    T result = a < b ? a : b;
    return result;
}

T max(T)(T a, T b){
    T result = a > b ? a : b;
    return result;
}

T abs(T)(T a){
    T result = a < 0 ? -a : a;
    return result;
}

struct Canvas{
    uint[] pixels;
    uint   width;
    uint   height;
}

Canvas canvas_from_ximage(XImage* source){
    auto canvas_w = source.width;
    auto canvas_h = source.height;
    auto pixels = (cast(uint*)source.data)[0 .. canvas_w*canvas_h];
    Canvas result = Canvas(pixels, canvas_w, canvas_h);
    return result;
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

void sleep_ns(ulong ns){
    import core.sys.linux.time;

    if(ns > 0){
        timespec ts;
        ts.tv_sec  = ns / 1000000000;
        ts.tv_nsec = ns % 1000000000;
        // NOTE: nanosleep can fail when a signal is raised. If this happens it returns -1.
        // In that case we try the function again.
        while(nanosleep(&ts, null) == -1){

        }
    }
}

ulong get_timestamp_ns(){
    import core.sys.linux.time;

    timespec ts;
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts);
    ulong result = ts.tv_sec * 1000000000 + ts.tv_nsec;
    return result;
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

void flip_backbuffer(Display* display, Window window, GC gc){
    // NOTE: Backbuffer probably needs to be the same size as the window.
    // TODO: Assert this is true!
    XPutImage(
        display, window, gc, g_backbuffer,
        0, 0, 0, 0, g_backbuffer.width, g_backbuffer.height
    );
}

bool get_screen_work_area(Display* display, Window root_window, Bounds* bounds){
    if(g_atom_NET_WORKAREA != None){
        // The following is partially adapted from Google's AI response. Here's the only source
        // I can find that relates to this (the sources cited by the AI were not all that
        // related, as usual).
        // https://specifications.freedesktop.org/wm/latest/ar01s03.html
        int format = void;
        ubyte* data = void;
        ulong bytes_remaining, count, type = void;
        bool found_property = XGetWindowProperty(
            display, root_window, g_atom_NET_WORKAREA, 0L, cast(long)4, False,
            XA_CARDINAL, &type, &format, &count, &bytes_remaining, &data
        ) == Success;

        scope(exit) if(data) XFree(data);

        if(found_property && data && type == XA_CARDINAL
        && format == long.sizeof*4 && count == 4){
            long* props = cast(long*)data;
            bounds.x = cast(int)props[0];
            bounds.y = cast(int)props[1];
            bounds.w = cast(int)props[2];
            bounds.h = cast(int)props[3];

            return true;
        }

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

void draw_rect_outline(Bounds bounds, uint color, int border, Canvas canvas){
    int max_x = min(canvas.width, bounds.x + bounds.w);
    int max_y = min(canvas.height, bounds.y + bounds.h);

    float center_x = (cast(float)bounds.x + bounds.w * 0.5f);
    float center_y = (cast(float)bounds.y + bounds.h * 0.5f);
    int half_w = bounds.w / 2;
    int half_h = bounds.h / 2;

    for(auto y = bounds.y; y <= max_y; y++){
        for(auto x = bounds.x; x <= max_x; x++){
            auto dx = abs(center_x - cast(float)x);
            auto dy = abs(center_y - cast(float)y);

            // TODO: This is MUCH less efficient than drawing four rectangles.
            if(dx >= half_w - border || dy >= half_h - border)
                canvas.pixels[x + y * canvas.width] = color;
        }
    }
}

bool is_point_inside_bounds(Bounds bounds, int x, int y){
    bool result = x >= bounds.x && x <= bounds.x + bounds.w
               && y >= bounds.y && y <= bounds.y + bounds.h;
    return result;
}

void main(){
    auto display = XOpenDisplay(null);
    if(!display){
        writeln("Fatal: Failed to open display.");
        return;
    }
    scope(exit) XCloseDisplay(display);

    // Get Atoms
    g_atom_NET_WORKAREA = XInternAtom(display, "_NET_WORKAREA", False);

    int screen = DefaultScreen(display);
    auto root_window = RootWindow(display, screen);
    Bounds work_area = void;
    if(!get_screen_work_area(display, root_window, &work_area)){
        writeln("Fatal: Failed to get root window dimensions.");
        return;
    }

    uint window_w = work_area.w;
    uint window_h = work_area.h / 4;
    uint window_x = 0;
    uint window_y = work_area.x + work_area.h - window_h;

    auto overlay_window = XCreateSimpleWindow(display, root_window, window_x, window_y, window_w, window_h, 0, 0, 0);
    if(!overlay_window){
        assert(0);
    }
    scope(exit) XDestroyWindow(display, overlay_window);

    ulong attributes_mask = CWEventMask|CWBackPixel|CWBitGravity|CWBackPixmap|CWOverrideRedirect;
    XSetWindowAttributes attributes;
    attributes.event_mask = FocusChangeMask| ExposureMask | StructureNotifyMask
        | KeyPressMask | KeyReleaseMask | ButtonPressMask | PointerMotionMask;
    attributes.background_pixmap = None; // TODO: Background pixmap? Does this mean we can make a framebuffer here?
    attributes.bit_gravity = StaticGravity;
    attributes.override_redirect = True;
    XChangeWindowAttributes(display, overlay_window, attributes_mask, &attributes);

    GC gc = DefaultGC(display, DefaultScreen(display));

    XFlush(display);

    int cursor_x = 0;
    int cursor_y = 0;

    int button_margins = 8;
    auto close_bounds = Bounds(
        window_w - button_margins - 32,
        button_margins,
        32,
        32
    );

    bool config_mode = false;
    float time_sec = 0;
    //float work_time_sec  = 3.0f * 60.0f;
    //float break_time_sec =  5.0f * 60.0f;
    float work_time_sec  = 3.0f;
    float break_time_sec =  2.0f;

    auto timestamp_ns = get_timestamp_ns();
    auto prev_timestamp_ns = timestamp_ns;
    bool overlay_visible = true;

    bool running = true;
    while(running){
        XEvent evt = void;
        // TODO: Should we wait on events when the configuration window is open (once we add that)?
        while(XEventsQueued(display, QueuedAlready)){
            XNextEvent(display, &evt);
            switch(evt.type){
                default: break;

                case ButtonPress:{
                    if(is_point_inside_bounds(close_bounds, cursor_x, cursor_y)){
                        running = false;
                    }

                } break;

                case MotionNotify:{
                    cursor_x = evt.xmotion.x;
                    cursor_y = evt.xmotion.y;
                } break;
            }
        }

        timestamp_ns = get_timestamp_ns();
        float elapsed_sec = cast(float)(timestamp_ns - prev_timestamp_ns) / 1000000000.0f;
        prev_timestamp_ns = timestamp_ns;

        time_sec += elapsed_sec;

        float t = fmodf(time_sec, work_time_sec + break_time_sec);
        if(t > work_time_sec){
            if(!overlay_visible){
                XMapWindow(display, overlay_window);
                overlay_visible = true;
            }
        }
        else{
            if(overlay_visible){
                XUnmapWindow(display, overlay_window);
                overlay_visible = false;
            }
        }

        if(overlay_visible){
            auto backbuffer = get_backbuffer(display, overlay_window, window_w, window_h);
            auto canvas = canvas_from_ximage(backbuffer);

            uint font_color = 0xffffffff;

            canvas.pixels[] = 0xff0066ff;
            draw_rect_outline(close_bounds, font_color, 1, canvas);

            flip_backbuffer(display, overlay_window, gc);

            if(running)
                sleep_ns(cast(ulong)(0.25f*1000000000.0f));
        }
        XFlush(display);
    }
}
