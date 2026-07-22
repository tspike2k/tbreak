#!/bin/bash
dmd -Isrc -J./data -I/usr/include/ src/tbreak.d -of=./bin/tbreak
