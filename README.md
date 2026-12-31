# mime_guess

Minimal MIME guessing for Crystal. No libmagic, system MIME database, or extra shards.

## Installation

```yaml
dependencies:
  mime_guess:
    github: crystal-china/mime_guess
```

## API

| Method | Behavior |
| --- | --- |
| `from_extension?` | Look up an extension, with or without a dot; unknown returns `nil`. |
| `from_filename?` | Look up the final filename extension; unknown returns `nil`. |
| `from_io?` | Read up to 4 KiB of file headers; unknown returns `nil`. |
| `guess` | Accept a filename or path and return `{extension, mime_type}`. Without an extension, try the supplied IO. |

```crystal
require "mime_guess"

MimeGuess.from_extension?(".PNG") # => "image/png"
MimeGuess.from_filename?("report.pdf") # => "application/pdf"
MimeGuess.from_io?(IO::Memory.new("fLaC")) # => "audio/flac"

extension, mime_type = MimeGuess.guess(
  "document",
  io: IO::Memory.new("%PDF-1.7"),
)

extension # => ".pdf"
mime_type # => "application/pdf"

extension, mime_type = MimeGuess.guess("/backups/archive.TAR.GZ")
extension # => ".tar.gz"
mime_type # => "application/gzip"
```

Lookups ignore extension case. An unknown extension does not trigger content detection;
`guess` preserves that extension and returns `application/octet-stream`.
Known extensions are collected consecutively from right to left: `archive.tar.gz`
keeps `.tar.gz`, while `report.final.pdf` keeps `.pdf`. MIME uses only the final
extension. Results use lowercase extensions; missing extensions are inferred from
headers, falling back to `.bin` when unrecognized or no IO is supplied.
Header detection selects a canonical extension directly (for example, `.jpg`
for JPEG and `.tiff` for TIFF), without reverse-searching the MIME table.
SVG is identified by its filename extension only, not by inspecting IO content.
AVIF detection checks `avif`/`avis` in the major or compatible brands of the first
ordinary `ftyp` box. The complete box must fit within the 4 KiB header; truncated,
unaligned, zero-sized and extended-size boxes are not supported. Bytes in the
minor version or subsequent boxes are not treated as compatible brands.
The same bounded `ftyp` check recognizes MP4 major brands `mp41`, `mp42`, `M4V `
and QuickTime's `qt  `, returning `.mp4` / `video/mp4` or `.mov` /
`video/quicktime`. Recognized major brands take precedence over compatible brands.
Generic `isom`/`iso2` alone and MP4/MOV brands appearing only in the compatible
list are not classified as video; tracks and codecs are not inspected.
Media header detection includes AVI, FLV v1, MPEG program/video streams, ASF,
and Ogg v0. It identifies containers, not codecs or browser playback support;
generic Ogg content uses `.ogx` and `application/ogg`.
Standard 188-byte MPEG-TS is detected from four aligned packet headers and uses
`.ts` / `video/mp2t` for both filename and content guessing. Detection requires
at least 568 bytes; 192/204-byte variants and arbitrary starting offsets are not
supported. This checks sync bytes and non-reserved adaptation-field-control
values, not complete stream validity.

**Pass a filename or path to `guess`, not an extension such as `.tar.gz`.**
It does not distinguish extension expressions from filenames: `.tar.gz` is treated
as a hidden filename with the extension `.gz`, not as the compound suffix `.tar.gz`.
No filename validation or required keyword argument is imposed.

```crystal
MimeGuess.guess("archive.tar.gz") # => {".tar.gz", "application/gzip"}
MimeGuess.guess(".tar.gz")        # => {".gz", "application/gzip"} (hidden filename)
MimeGuess.from_extension?(".gz")  # => "application/gzip" (explicit extension lookup)
```

IO reads consume bytes from the current position without closing or rewinding it.
These are type guesses, not file validation. The shard does not save or rename files.

## Development

Requires Crystal 1.22.2+. Run `crystal spec`.

MIT licensed. The table is adapted from Rust's mime_guess; source links and upstream
license notices are retained in `src/mime_guess/mime_types.cr`.
