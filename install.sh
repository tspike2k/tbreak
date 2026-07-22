#!/bin/bash
./build.sh
cp ./bin/tbreak ~/.local/bin/tbreak
cp ./data/icon.png ~/.local/share/icons/hicolor/256x256/apps/tbreak.png

# .desktop files use absolute paths. To install to a generic machine, it would be nice if
# we could use the ~ symbol to expand to the user's home directory. However, that only
# works inside a shell. Here we use sed to replace the ~ symbol in the .desktop file with
# the path to the user's home directory. Note we need to use double-quotes when calling sed
# to expand variables.
# Source:
# https://stackoverflow.com/a/48661704
sed "s,~,$HOME,g" ./data/tbreak.desktop > $HOME/.local/share/applications/tbreak.desktop
