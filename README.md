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
`guess` treats its input as a filename, not an extension expression: `.tar.gz`
is a hidden filename with the extension `.gz`. Use `from_extension?` for explicit
extension lookups.
IO reads consume bytes from the current position without closing or rewinding it.
These are type guesses, not file validation. The shard does not save or rename files.

## Development

Requires Crystal 1.22.2+. Run `crystal spec`.

MIT licensed. The table is adapted from Rust's mime_guess; source links and upstream
license notices are retained in `src/mime_guess/mime_types.cr`.
