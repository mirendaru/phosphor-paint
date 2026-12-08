# Phosphor Paint

A small native macOS paint program with two skins over one drawing engine.

![Phosphor Paint](docs/phosphor.png)

- **Phosphor Paint** — a single-colour amber "instrument display" interface:
  square geometry, monospaced type, inverse video for selection, pixel rulers.
- **Paint** — a homage to the classic late-90s/early-2000s desktop paint program.

Both are plain Swift + AppKit with fully custom-drawn window chrome. There is
no Xcode project; the scripts call `swiftc` directly.

## Build

Requires macOS 15 and the Xcode command line tools.

```bash
./build-phosphor.sh   # build/Phosphor Paint.app
./build.sh            # build/Paint.app
```

## Layout

| Path | Contents |
| --- | --- |
| `Sources/` | Drawing engine (`PixelCanvas`, `PaintDocument`, `Tools`, `CanvasView`, `Icons`, `Controller`) plus the classic skin |
| `SourcesPhosphor/` | The Phosphor skin: `Theme`, `Chrome`, `Panels`, `Layout`, `Dialogs`, `main` |

The Phosphor build compiles the six engine files together with
`SourcesPhosphor/`. Colours and fonts live in `SourcesPhosphor/Theme.swift`.

## Features

16 tools (free-form and rectangular select, eraser, fill, colour picker,
magnifier, pencil, brush, airbrush, text, line, curve, rectangle, polygon,
ellipse, rounded rectangle), flip/rotate, stretch/skew, invert, canvas
attributes, and BMP/PNG/JPEG/GIF/TIFF open and save.

## License

MIT. Not affiliated with or endorsed by Microsoft.
