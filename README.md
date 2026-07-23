# tbreak

A break reminder application

## About

This is a Xlib application that reminds the user to take regular breaks from the computer in order to reduce muscle strain. At regular intervals (30 minutes by default) the application will display an overlay window reminding the user to take a break. After the break timer has ended (5 minutes by default), the overlay will disappear.

This is an enhanced version of [Tbreaker](https://github.com/tspike2k/Tbreaker).

## Features

- A single source file of less than 1000 lines of code.
- Font file is baked into executable. No need to read from the filesystem.
- Rendering is done in software. No need for OpenGl or Vulkan backends.
- Liberal use of nanosleep to reduce CPU usage.

## License

Boost Software License 1.0

## Credits

Concept inspired by [Take a Break](https://launchpad.net/takeabreak) by Jacob Vlijm

Icon based on [Stopwatch](https://openclipart.org/detail/185199/stopwatch) by ousia

