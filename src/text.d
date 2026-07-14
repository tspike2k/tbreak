/*
Authors:   tspike (github.com/tspike2k)
Copyright: Copyright (c) 2026
License:   Boost Software License 1.0 (see accompanying LICENSE file or visit https://www.boost.org/LICENSE_1_0.txt)
*/

import memory;
import std.stdio;

void main(){
    foreach(line; iterate_lines("")){
        writeln(line);
    }

    foreach(line; iterate_lines("test")){
        writeln(line);
    }

    pragma(msg, long.min);
    pragma(msg, long.max);

    char[32] buffer;
    writeln(format_int(long.min, buffer));
    writeln(format_int(long.max, buffer));
}
