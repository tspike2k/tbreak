/*
Authors:   tspike (github.com/tspike2k)
Copyright: Copyright (c) 2025
License:   Boost Software License 1.0 (see accompanying LICENSE file or visit https://www.boost.org/LICENSE_1_0.txt)
*/

public nothrow @nogc: // TODO: Make this configurable?

private import std.traits;

////
//
// Buffers
//
////

struct Buffer{
    void[] data;
    size_t cursor;
}

struct Buffer_Restore{
    nothrow @nogc:

    Buffer *buffer;
    size_t  restore_point;

    ~this(){
        buffer.cursor = restore_point;
    }
}

Buffer_Restore restore_buffer(Buffer *buffer){
    auto result = Buffer_Restore(buffer, buffer.cursor);
    return result;
}

////
//
// Strings
//
////

alias String  = const(char)[];
alias P_String = inout(char)[]; // Strings used for function parameters. Allows for passing/returning both constant and mutable character arrays.
alias C_String = const(char)*;  // Null-terminated C strings.

private __gshared immutable char[] g_int_lowercase = "0123456789abcdefxp";

bool is_alphabetical(char c){
    bool result = (c >= 'a' && c <= 'z')
                || (c >= 'A' && c <= 'Z');
    return result;
}

bool is_whitespace(char c){
    bool result = (c == ' ')
               || (c == '\t')
               || (c == '\v')
               || (c == '\f')
               || (c == '\n')
               || (c == '\r');
    return result;
}

bool is_match(P_String a, P_String b){
    if(a.length != b.length) return false;

    foreach(i, c; a){
        if(b[i] != c) return false;
    }
    return true;
}

P_String eat_line(ref P_String reader){
    auto result = reader;

    char prev_c = '\0';
    auto next = reader.length;
    foreach(i, c; reader){
        if(c == '\n'){
            // Handle Windows style line ends
            if(prev_c == '\r')
                result = reader[0 .. i-1];
            else
                result = reader[0 .. i];

            next = i;
            break;
        }
    }
    reader = reader[next .. $];
    return result;
}

auto iterate_lines(String s){
    struct Range{
        nothrow @nogc:

        String source;
        bool empty;

        String front(){
            auto result = eat_line(source);
            return result;
        }

        void popFront(){
            empty = source.length == 0;
        }
    }

    Range result = Range(s, s.length == 0);
    return result;
}

char[] format_integer(T)(T value, ref char[32] buffer, uint base = 10)
if(isIntegral!T){
    assert(base <= 16);

    buffer[$-1] = '0';
    size_t place = buffer.length-1;

    static if(!isUnsigned!T){
        // If T is a signed type then the absolute value of T.min can only be safely stored in
        // the unsigned version of T. That is what we're doing here.
        alias U = Unsigned!(Unqual!T);
        U n = void;
        bool is_negative = void;
        if(value < 0){
            is_negative = true;
            n = cast(U)-value;
        }
        else{
            is_negative = false;
            n = cast(U)value;
        }
    }
    else
        Unqual!T n = value;

    for(size_t i = buffer.length; i > 0 && n != 0; i--){
        char c = g_int_lowercase[n % base];
        place = i-1;
        buffer[place] = c;
        n /= base;
    }

    static if(!isUnsigned!T){
        if(is_negative){
            place--;
            buffer[place] = '-';
        }
    }

    auto result = buffer[place .. $];
    return result;
}



version(none) String float_to_string(f32 f, u32 precision, char *buffer, size_t buffer_size){
    assert(buffer_size >= 512);

    // TODO: Use stb_printf for float formatting
    snprintf(buffer, buffer_size, "%f", f);
    String result = {buffer, strlen(buffer)};

    // Auto-precision. Snip off trailing zeroes.
    if(precision == 0 && result.size > 0){
        size_t cursor = result.size-1;
        while(cursor > 0){
            char c    = result.text[cursor];
            char peek = result.text[cursor-1];
            if(peek == '.' || c != '0'){
                break;
            }
            cursor--;
        }
        result.size = cursor+1;
    }

    return result;
}
