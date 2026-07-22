/*
Authors:   tspike (github.com/tspike2k)
Copyright: Copyright (c) 2025
License:   Boost Software License 1.0 (https://www.boost.org/LICENSE_1_0.txt)
*/

// To compile:
// dmd -g -i -Isrc -I/usr/include/ src/overlay.d

/+
TODO:
    - Allow text (or command-line?) configuration of timer settings.
    - Show a startup screen so the user knows it's actually running.
    - Configuration window that is opened with a panel icon? Seems a bit hardcore.
+/

pragma(lib, "X11");

import X11.Xlib;
import X11.Xutil;

import core.stdc.stdlib : malloc;
import core.stdc.string : memcpy, memset, strlen;
import core.stdc.math : fmodf, floorf, ceilf;
import std.stdio;

enum Atom XA_CARDINAL = 6; // NOTE: dmd can't seem to get this type when you import X11.Xatom.

__gshared XImage* g_backbuffer;
__gshared Atom    g_atom_NET_WORKAREA;

alias String = const(char)[];

struct Bounds{
    int x, y, w, h;
}

struct Canvas{
    uint[] pixels;
    uint   width;
    uint   height;
}

struct Vec2{
    float x, y;

    Vec2 opBinary(string op)(Vec2 rhs)
    if(op == "+" || op == "-" || op == "*"){
        Vec2 result = void;
        foreach(i, ref c; result.tupleof){
            result.tupleof[i] = mixin("this.tupleof[i] " ~ op ~ " rhs.tupleof[i]");
        }
        return result;
    }

    Vec2 opBinary(string op)(float rhs)
    if(op == "*"){
        Vec2 result = void;
        foreach(i, ref c; result.tupleof){
            result.tupleof[i] = mixin("this.tupleof[i] " ~ op ~ " rhs");
        }
        return result;
    }
}

struct Vec4{
    float r, g, b, a;
}

struct Font_Kerning_Pair{
    uint a;
    uint b;
};

struct Font_Glyph{
    uint width;
    uint height;
    uint advance;
    Vec2 offset;
    Vec2 uv_min;
    Vec2 uv_max;
}

struct Font_Header{
    uint magic;
    uint file_version;
}

struct Font_Info{
    uint height;
    uint stroke;
    uint fill_color;
    uint stroke_color;
    uint[4] reserved;
}

struct Font{
    Font_Header header;
    uint         font_info_offset;
    uint         line_gap;
    uint         cap_height;
    uint         char_height; // NOTE: Maximum character height
    uint         glyphs_count;
    uint 		 glyphs_codepoint_offset;
    uint 		 glyphs_offset;
    uint         kerning_pairs_count;
    uint 		 kerning_pairs_offset;
    uint         kerning_advance_offset;
    uint 		 img_width;
    uint 		 img_height;
    uint		 img_pixels_offset;
    uint		 expected_size; // Expected size of the file. If we load the file and it's less than this, there was some sort of error.
    uint[8]      reserved;
    uint[8]      user_data;
}

immutable void[] font_big_memory = import("font_big.fnt");

T min(T)(T a, T b){
    T result = a < b ? a : b;
    return result;
}

T max(T)(T a, T b){
    T result = a > b ? a : b;
    return result;
}

void clamp(T)(T *a, T min, T max){
    *a = *a < min ? min : (*a > max ? max : *a);
}

T abs(T)(T a){
    T result = a < 0 ? -a : a;
    return result;
}

float font_get_kerning_advance(Font* font, uint prev_codepoint, uint codepoint){
    ubyte* base = cast(ubyte *)font;
    Font_Kerning_Pair *kerning_pairs = cast(Font_Kerning_Pair *)&base[font.kerning_pairs_offset];
    float *kerning_advance = cast(float *)&base[font.kerning_advance_offset];

    float result = 0.0f;
    foreach(i; 0..font.kerning_pairs_count){
        Font_Kerning_Pair *entry = &kerning_pairs[i];
        if(entry.a == prev_codepoint && entry.b == codepoint){
            result = kerning_advance[i];
            break;
        }
    }

    return result;
}

Font_Glyph* font_get_glyph(Font* font, uint codepoint){
    // IMPORTANT! Code that calls this function should test to ensure the font contains glyphs.
    assert(font.glyphs_count > 0);

    ubyte *base           = cast(ubyte *)font;
    uint *codepoints    = cast(uint *)&base[font.glyphs_codepoint_offset];
    Font_Glyph *glyphs = cast(Font_Glyph *)&base[font.glyphs_offset];

    // The first glyph is always the Null Glyph.
    Font_Glyph *result = &glyphs[0];
    foreach(i; 0..font.glyphs_count){
        if(codepoints[i] == codepoint){
            result = &glyphs[i];
            break;
        }
    }

    return result;
}

float font_get_text_width(Font* font, const char *text, size_t text_len){
    if(font.glyphs_count == 0) return 0;

    uint prev_codepoint = 0;
    float result = 0;
    foreach(i; 0..text_len){
        char c = text[i];
        // TODO: Account for line endings?

        Font_Glyph *glyph   = font_get_glyph(font, c);
        float kerning = font_get_kerning_advance(font, prev_codepoint, c);
        result += kerning;
        result += cast(float)glyph.advance;
        prev_codepoint = c;
    }
    return result;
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

uint blend_colors_premultiplied_alpha(uint source, uint dest){
    // Blending code adapted from Handmade Hero.
    // TODO: Cite which day of Handmade Hero it was from

    // TODO: Gamma corrected colors? See here for more information:
    // https://www.youtube.com/watch?v=fVyzTKCfchw&feature=youtu.be&t=3275
    Vec4 s = Vec4(
        cast(float)((source >> 16) & 0xff), cast(float)((source >>  8) & 0xff),
        cast(float)((source >>  0) & 0xff), cast(float)((source >> 24) & 0xff)
    );

    Vec4 d = Vec4(
        cast(float)((dest >> 16) & 0xff), cast(float)((dest >>  8) & 0xff),
        cast(float)((dest >>  0) & 0xff), cast(float)((dest >> 24) & 0xff)
    );

    float rsa = (s.a / 255.0f);
    float rda = (d.a / 255.0f);
    float inv_rsa = (1.0f - rsa);
    Vec4 out_c = Vec4(
        inv_rsa*d.r + s.r,
        inv_rsa*d.g + s.g,
        inv_rsa*d.b + s.b,
        (rsa + rda  - rsa * rda) * 255.0f
    );
    uint result = (cast(uint)out_c.a) << 24 | (cast(uint)out_c.r) << 16
                | (cast(uint)out_c.g) <<  8 | (cast(uint)out_c.b) <<  0;

    return result;
}

uint color_from_v4(Vec4 v){
    uint cr = cast(uint)(v.r * 255.0f);
    uint cg = cast(uint)(v.g * 255.0f);
    uint cb = cast(uint)(v.b * 255.0f);
    uint ca = cast(uint)(v.a * 255.0f);

    uint result = (cr << 0) | (cg << 8) | (cb << 16) | (ca << 24);
    return result;
}

Vec4 v4_from_color(uint c){
    ubyte r = cast(ubyte)((c >>  0) & 0xff);
    ubyte g = cast(ubyte)((c >>  8) & 0xff);
    ubyte b = cast(ubyte)((c >> 16) & 0xff);
    ubyte a = cast(ubyte)((c >> 24) & 0xff);

    Vec4 result = Vec4(
        (cast(float)r) / 255.0f,
        (cast(float)g) / 255.0f,
        (cast(float)b) / 255.0f,
        (cast(float)a) / 255.0f
    );
    return result;
}

uint tint_color(uint ar, uint br){
    Vec4 a = v4_from_color(ar);
    Vec4 b = v4_from_color(br);

    float alpha = a.a * b.a;
    uint result = color_from_v4(Vec4(a.r * b.r, a.g * b.g, a.b * b.b, alpha));
    return result;
}

void draw_glyph(Vec2 baseline, uint color, Font_Glyph *glyph, Canvas font_bitmap, Canvas dest){
    int min_x = cast(int)(baseline.x + glyph.offset.x);
    int max_x = min_x + glyph.width;
    int min_y = cast(int)(baseline.y - glyph.height - glyph.offset.y);
    int max_y = cast(int)(baseline.y - glyph.offset.y);

    // TODO: Clipping the rects causes incorrect UVs, making text look halfhazardly placed.
    // Figure out how to fix this.
    clamp(&min_x, 0, cast(int)dest.width);
    clamp(&max_x, 0, cast(int)dest.width);
    clamp(&min_y, 0, cast(int)dest.height);
    clamp(&max_y, 0, cast(int)dest.height);

    int uv_x = cast(int)(glyph.uv_min.x * font_bitmap.width);
    int uv_y = cast(int)(glyph.uv_min.y * font_bitmap.height);

    foreach(y; min_y .. max_y){
        foreach(x; min_x .. max_x){
            uint *dest_color = &dest.pixels[x + y * dest.width];
            uint source_color = font_bitmap.pixels[x - min_x + uv_x + (y - min_y + uv_y) * font_bitmap.width];
            uint tint = tint_color(color, source_color);
            *dest_color = blend_colors_premultiplied_alpha(tint, *dest_color);
        }
    }
}

Canvas get_font_bitmap(Font *font){
    ubyte *font_base = cast(ubyte*)font;
    uint *pixels_raw = cast(uint*)&font_base[font.img_pixels_offset];
    auto result = Canvas(pixels_raw[0 .. font.img_width*font.img_height], font.img_width, font.img_height);
    return result;
}

void draw_text(Vec2 baseline, uint color, Font *font, String text, Canvas dest){
    if(font.glyphs_count == 0) return;

    Vec2 pen = Vec2(floorf(baseline.x), floorf(baseline.y));
    uint prev_codepoint = '\0';
    foreach(i; 0..text.length){
        char c = text[i];

        // When to apply kerning based on sample code from here:
        // https://freetype.org/freetype2/docs/tutorial/step2.html#:~:text=c.%20Kerning
        Font_Glyph *glyph = font_get_glyph(font, c);
        float kerning = font_get_kerning_advance(font, prev_codepoint, c);
        pen.x += kerning;

        draw_glyph(pen, color, glyph, get_font_bitmap(font), dest);

        pen.x += cast(float)glyph.advance;
        prev_codepoint = c;
    }
}

void print_font_info(Font *font){
    ubyte *font_base = cast(ubyte*)font;
    Font_Info *info = cast(Font_Info *)&font_base[font.font_info_offset];
    const char *font_name = cast(char *)&font_base[font.font_info_offset + Font_Info.sizeof];
    writeln(font_name[0 .. strlen(font_name)], "(", info.height, ")");
}

bool is_point_inside_bounds(Bounds bounds, int x, int y){
    bool result = x >= bounds.x && x <= bounds.x + bounds.w
               && y >= bounds.y && y <= bounds.y + bounds.h;
    return result;
}

String gen_time_text(Timer_Val tv, char[] buffer){
    import core.stdc.stdio;
    snprintf(buffer.ptr, buffer.length, "%02d:%02d:%02d", tv.hours, tv.minutes, tv.seconds);
    String result = buffer[0 .. strlen(buffer.ptr)];
    return result;
}

struct Timer_Val{
    uint hours, minutes, seconds;
}

Timer_Val to_timer_val(float t, float target_t){
    Timer_Val result;

    if(t > 0.0001f){
        auto t0 = target_t - t;
        result.hours   = cast(uint)(t0 / (60.0f * 60.0f));
        result.minutes = cast(uint)(fmodf(t0 / 60.0f, 60.0f));
        result.seconds = cast(uint)(fmodf(t0, 60.0f));
    }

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

    bool config_mode = false;
    float time_sec = 0;
    float work_time_sec  = 30.0f*60.0f;
    float break_time_sec =  5.0f*60.0f;

    auto timestamp_ns = get_timestamp_ns();
    auto prev_timestamp_ns = timestamp_ns;
    bool overlay_visible = true;

    Font* font_big = cast(Font*)font_big_memory;
    print_font_info(font_big);

    Timer_Val prev_timer_val;

    bool mouse_left_clicked = false;
    bool running = true;
    while(running){
        XEvent evt = void;
        // TODO: Should we wait on events when the configuration window is open (once we add that)?
        while(XEventsQueued(display, QueuedAlready)){
            XNextEvent(display, &evt);
            switch(evt.type){
                default: break;

                case ButtonPress:{
                    mouse_left_clicked = true;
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
            int button_margins = 8;
            auto close_bounds = Bounds(
                window_w - button_margins - 32,
                button_margins,
                32,
                32
            );

            if(mouse_left_clicked && is_point_inside_bounds(close_bounds, cursor_x, cursor_y)){
                running = false;
            }

            assert(t >= work_time_sec);
            auto timer_val = to_timer_val(t - work_time_sec, break_time_sec);
            // NOTE: Only redraw when the text changes.
            if(timer_val != prev_timer_val){
                prev_timer_val = timer_val;

                Vec2 window_center = Vec2(window_w, window_h)*0.5f;

                auto backbuffer = get_backbuffer(display, overlay_window, window_w, window_h);
                auto canvas = canvas_from_ximage(backbuffer);

                uint font_color = 0xffffffff;

                canvas.pixels[] = 0xff0066ff;
                draw_rect_outline(close_bounds, font_color, 1, canvas);

                Vec2 close_center = Vec2(close_bounds.x, close_bounds.y) + Vec2(close_bounds.w, close_bounds.h)*0.5f;
                auto x_glyph = font_get_glyph(font_big, 'x');
                draw_glyph(
                    close_center + Vec2(-(x_glyph.width * 0.5f) + 1.0f, x_glyph.height*0.5f),
                    0xffffffff, x_glyph, get_font_bitmap(font_big), canvas
                );

                auto heading_text = "Time to take a break.";
                auto tw = font_get_text_width(font_big, heading_text.ptr, heading_text.length);
                auto tp = window_center + Vec2(-tw*0.5f, 0);

                draw_text(tp, 0xffffffff, font_big, heading_text, canvas);

                char[16] text_buffer;
                auto time_text = gen_time_text(timer_val, text_buffer);
                tw = font_get_text_width(font_big, time_text.ptr, time_text.length);
                tp = window_center + Vec2(-tw*0.5f, font_big.line_gap);
                draw_text(tp, 0xffffffff, font_big, time_text, canvas);

                flip_backbuffer(display, overlay_window, gc);
            }
        }

        // TODO: If the overlay isn't visible, we can wait for much longer. Closer to the break timer.
        if(running)
            sleep_ns(cast(ulong)(0.25f*1000000000.0f));

        XFlush(display);
    }
}
