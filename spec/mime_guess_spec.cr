require "./spec_helper"

private class UnreadMimeSource < IO
  def read(slice : Bytes) : Int32
    raise "Filename lookup must not read IO"
  end

  def write(slice : Bytes) : NoReturn
    raise IO::Error.new("Read-only source")
  end
end

describe MimeGuess do
  it "recognizes aligned 188-byte MPEG-TS packets with valid control fields" do
    content = ("\x47\x1f\xff\x10" + "\xff" * 184) * 4

    {content.byte_slice(0, 568), content, content + "trailing bytes"}.each do |header|
      MimeGuess.guess(
        "stream",
        io: IO::Memory.new(header),
      ).should eq({".ts", "video/mp2t"})

      MimeGuess.from_io?(IO::Memory.new(header)).should eq("video/mp2t")
    end

    MimeGuess.from_filename?("stream.ts").should eq("video/mp2t")
  end

  it "rejects incomplete, misaligned or invalid MPEG-TS headers" do
    packet = "\x47\x1f\xff\x10" + "\xff" * 184
    content = packet * 4

    {0, 188, 564, 565, 567}.each do |size|
      MimeGuess.from_io?(IO::Memory.new(content.byte_slice(0, size))).should be_nil
    end

    4.times do |index|
      {0, 3}.each do |field|
        broken = content.to_slice.dup
        broken[index * 188 + field] = 0
        MimeGuess.from_io?(IO::Memory.new(broken)).should be_nil
      end
    end

    {"x" + content, ("\x00" * 4 + packet) * 4, (packet + "\x00" * 16) * 4, "G" * 752}.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end

  it "accepts extensions with or without a dot and returns nil for unknown ones" do
    {"png", ".png", "PNG", ".PNG"}.each do |extension|
      MimeGuess.from_extension?(extension).should eq("image/png")
    end

    {"", ".", "fud-unknown", ".fud-unknown"}.each do |extension|
      MimeGuess.from_extension?(extension).should be_nil
    end
  end

  it "does not read IO when a filename has a known or unknown extension" do
    {
      "photo.PNG"         => "image/png",
      "photo.fud-unknown" => "application/octet-stream",
    }.each do |filename, expected|
      MimeGuess.guess(
        filename,
        io: UnreadMimeSource.new,
      )[1].should eq(expected)
    end
  end

  it "uses file headers only when the filename has no extension" do
    {"", "document", ".hidden", "dir.png/document"}.each do |filename|
      MimeGuess.guess(
        filename,
        io: IO::Memory.new("%PDF-1.7"),
      ).should eq({".pdf", "application/pdf"})
    end

    MimeGuess.guess("document").should eq({".bin", "application/octet-stream"})
    MimeGuess.guess(
      "document",
      io: IO::Memory.new("unrecognized content"),
    ).should eq({".bin", "application/octet-stream"})
  end

  it "returns normalized suffixes from filenames and paths, not extension expressions" do
    {
      "/backup/archive.TAR.GZ" => ".tar.gz",
      "archive.pdf.zip"        => ".pdf.zip",
      "report.final.pdf"       => ".pdf",
      "folder.tar/report.gz"   => ".gz",
      "archive.tar.myformat"   => ".myformat",
      "photo.MYFORMAT"         => ".myformat",
      ".tar.gz"                => ".gz",
      "document"               => ".bin",
    }.each do |filename, extension|
      actual_extension, mime_type = MimeGuess.guess(filename)

      actual_extension.should eq(extension)
      mime_type.should eq(MimeGuess.from_filename?(filename) || MimeGuess::FALLBACK_MIME_TYPE)
    end

    extension, mime_type = MimeGuess.guess(
      "document",
      io: IO::Memory.new("%PDF-1.7"),
    )

    extension.should eq(".pdf")
    mime_type.should eq("application/pdf")
  end

  it "returns canonical extensions directly from content detection" do
    headers = {
      "\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01"       => {".jpg", "image/jpeg"},
      "\x89PNG\r\n\x1a\n\x00\x00\x00\x0d"          => {".png", "image/png"},
      "GIF89a\x01\x00\x01\x00\x00\x00"             => {".gif", "image/gif"},
      "RIFF\x16\x00\x00\x00WEBP"                   => {".webp", "image/webp"},
      "RIFF\x00\x00\x00\x00WAVE"                   => {".wav", "audio/wav"},
      "BM\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" => {".bmp", "image/bmp"},
      "II\x2a\x00\x08\x00\x00\x00\x00\x00\x00\x00" => {".tiff", "image/tiff"},
      "\x00\x00\x00\x10ftypavif\x00\x00\x00\x00"   => {".avif", "image/avif"},
      "fLaC"                                       => {".flac", "audio/flac"},
      "%PDF-"                                      => {".pdf", "application/pdf"},
      "PK\x03\x04"                                 => {".zip", "application/zip"},
      "\x1f\x8b\x08"                               => {".gz", "application/gzip"},
      "BZh"                                        => {".bz2", "application/x-bzip2"},
      "\xfd7zXZ\x00"                               => {".xz", "application/x-xz"},
      "\x28\xb5\x2f\xfd"                           => {".zst", "application/zstd"},
      "7z\xbc\xaf\x27\x1c"                         => {".7z", "application/x-7z-compressed"},
      "Rar!\x1a\x07\x00"                           => {".rar", "application/x-rar-compressed"},
      "Rar!\x1a\x07\x01\x00"                       => {".rar", "application/x-rar-compressed"},
      "\x00" * 257 + "ustar\x00"                   => {".tar", "application/x-tar"},
    }

    headers.each do |header, expected|
      MimeGuess.guess(
        "document",
        io: IO::Memory.new(header),
      ).should eq(expected)

      MimeGuess.from_io?(IO::Memory.new(header)).should eq(expected[1])
      MimeGuess.from_extension?(expected[0]).should eq(expected[1])
    end
  end

  it "limits header reads and leaves the caller's IO open at its new position" do
    source = IO::Memory.new("skip" + "%PDF-" + "x" * (4096 - 5) + "tail")
    source.skip(4)

    MimeGuess.from_io?(source).should eq("application/pdf")
    source.pos.should eq(4 + 4096)
    source.closed?.should be_false
    source.gets_to_end.should eq("tail")
  end

  it "recognizes FLAC and WAV without confusing other RIFF formats" do
    {
      "fLaC"                     => "audio/flac",
      "RIFF\x00\x00\x00\x00WAVE" => "audio/wav",
    }.each do |header, mime_type|
      MimeGuess.from_io?(IO::Memory.new(header)).should eq(mime_type)
    end

    {"fLa", "xfLaC", "RIFF\x00\x00\x00\x00WAV", "RIFF\x00\x00\x00\x00XXXX", "xxxx\x00\x00\x00\x00WAVE"}.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end

  it "recognizes simple media containers without identifying their codecs" do
    headers = {
      "RIFF\x00\x00\x00\x00AVI "                                         => {".avi", "video/x-msvideo"},
      "FLV\x01"                                                          => {".flv", "video/x-flv"},
      "\x00\x00\x01\xba"                                                 => {".mpg", "video/mpeg"},
      "\x00\x00\x01\xb3"                                                 => {".m2v", "video/mpeg"},
      "\x30\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c" => {".asf", "video/x-ms-asf"},
      "OggS\x00"                                                         => {".ogx", "application/ogg"},
    }

    headers.each do |header, expected|
      {header, header + "arbitrary payload"}.each do |content|
        MimeGuess.guess(
          "media",
          io: IO::Memory.new(content),
        ).should eq(expected)

        MimeGuess.from_io?(IO::Memory.new(content)).should eq(expected[1])
      end

      MimeGuess.from_filename?("media#{expected[0]}").should eq(expected[1])

      (0...header.bytesize).each do |size|
        MimeGuess.from_io?(IO::Memory.new(header.byte_slice(0, size))).should be_nil
      end

      MimeGuess.from_io?(IO::Memory.new("x" + header)).should be_nil
    end

    {"FLV\x02", "OggS\x01", "RIFF\x00\x00\x00\x00AVIX"}.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end

  it "recognizes POSIX and GNU TAR markers only at their fixed offset" do
    {"ustar\x00", "ustar "}.each do |marker|
      MimeGuess.from_io?(IO::Memory.new("\x00" * 257 + marker)).should eq("application/x-tar")
    end

    {"ustar\x00", "\x00" * 256 + "ustar\x00", "\x00" * 258 + "ustar\x00",
     "\x00" * 257 + "ustar", "\x00" * 257 + "ustarx", "\x00" * 512}.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end

  it "looks up the final filename extension without inspecting content" do
    {
      "photo.JPEG"       => "image/jpeg",
      "icon.svg"         => "image/svg+xml",
      "photo.avif"       => "image/avif",
      "manual.pdf"       => "application/pdf",
      "backup.tar.gz"    => "application/gzip",
      "archive.zip"      => "application/zip",
      "archive.7z"       => "application/x-7z-compressed",
      "backup.zst"       => "application/zstd",
      "report.docx"      => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
      "table.xlsx"       => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "movie.mp4"        => "video/mp4",
      "sound.flac"       => "audio/flac",
      "notes.md"         => "text/markdown",
      "missing/path.TXT" => "text/plain",
    }.each do |filename, mime_type|
      MimeGuess.from_filename?(filename).should eq(mime_type)
    end

    {"", "README", ".png", "file.", "file.fud-unknown", "dir.png/README"}.each do |filename|
      MimeGuess.from_filename?(filename).should be_nil
    end
  end

  it "recognizes PDF and common compression signatures without parsing their contents" do
    headers = {
      "%PDF-"                => "application/pdf",
      "PK\x03\x04"           => "application/zip",
      "PK\x05\x06"           => "application/zip",
      "PK\x07\x08"           => "application/zip",
      "\x1f\x8b\x08"         => "application/gzip",
      "BZh"                  => "application/x-bzip2",
      "\xfd7zXZ\x00"         => "application/x-xz",
      "\x28\xb5\x2f\xfd"     => "application/zstd",
      "7z\xbc\xaf\x27\x1c"   => "application/x-7z-compressed",
      "Rar!\x1a\x07\x00"     => "application/x-rar-compressed",
      "Rar!\x1a\x07\x01\x00" => "application/x-rar-compressed",
    }

    headers.each do |signature, mime_type|
      {signature, signature + "arbitrary content"}.each do |content|
        MimeGuess.from_io?(IO::Memory.new(content)).should eq(mime_type)
      end

      (0...signature.bytesize).each do |size|
        MimeGuess.from_io?(IO::Memory.new(signature.byte_slice(0, size))).should be_nil
      end

      MimeGuess.from_io?(IO::Memory.new("x" + signature)).should be_nil
    end
  end

  it "recognizes JPEG, PNG, GIF and WebP from their headers" do
    headers = {
      "\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01" => "image/jpeg",
      "\x89PNG\r\n\x1a\n\x00\x00\x00\x0d"    => "image/png",
      "GIF87a\x01\x00\x01\x00\x00\x00"       => "image/gif",
      "GIF89a\x01\x00\x01\x00\x00\x00"       => "image/gif",
      "RIFF\x16\x00\x00\x00WEBP"             => "image/webp",
    }

    headers.each do |header, mime_type|
      MimeGuess.from_io?(IO::Memory.new(header)).should eq(mime_type)
    end
  end

  it "recognizes AVIF major and compatible brands within the first ftyp box" do
    headers = {
      "\x00\x00\x00\x10ftypavif\x00\x00\x00\x00",
      "\x00\x00\x00\x10ftypavis\x00\x00\x00\x00",
      "\x00\x00\x00\x18ftypmif1\x00\x00\x00\x00miafavif",
      "\x00\x00\x00\x18ftypmsf1\x00\x00\x00\x00miafavis",
      "\x00\x00\x00\x18ftypmif1\x00\x00\x00\x00avifmiaf" + "following box",
      "\x00\x00\x10\x00ftypmif1\x00\x00\x00\x00" + "xxxx" * 1019 + "avif",
    }

    headers.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should eq("image/avif")
      MimeGuess.guess(
        "image",
        io: IO::Memory.new(header),
      ).should eq({".avif", "image/avif"})
    end
  end

  it "recognizes explicit MP4 and QuickTime major brands" do
    {
      "mp41" => {".mp4", "video/mp4"},
      "mp42" => {".mp4", "video/mp4"},
      "M4V " => {".mp4", "video/mp4"},
      "qt  " => {".mov", "video/quicktime"},
    }.each do |brand, expected|
      header = "\x00\x00\x00\x18ftyp#{brand}\x00\x00\x00\x00isomavif"

      MimeGuess.guess(
        "media",
        io: IO::Memory.new(header),
      ).should eq(expected)

      MimeGuess.from_io?(IO::Memory.new(header)).should eq(expected[1])
      MimeGuess.from_filename?("media#{expected[0]}").should eq(expected[1])
    end

    {"isom", "iso2", "mif1", "M4A ", "qtXX", "mp43"}.each do |brand|
      header = "\x00\x00\x00\x14ftyp#{brand}\x00\x00\x00\x00mp42"

      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end

    MimeGuess.from_io?(IO::Memory.new("\x00\x00\x00\x10ftypmp42")).should be_nil
  end

  it "recognizes BMP, TIFF and BigTIFF signatures" do
    headers = {
      "BM\x1a\x00\x00\x00\x00\x00\x00\x00\x1a\x00\x00\x00"         => "image/bmp",
      "II\x2a\x00\x08\x00\x00\x00\x00\x00\x00\x00"                 => "image/tiff",
      "MM\x00\x2a\x00\x00\x00\x08\x00\x00\x00\x00"                 => "image/tiff",
      "II\x2b\x00\x08\x00\x00\x00\x10\x00\x00\x00\x00\x00\x00\x00" => "image/tiff",
      "MM\x00\x2b\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x10" => "image/tiff",
    }

    headers.each do |header, mime_type|
      MimeGuess.from_io?(IO::Memory.new(header)).should eq(mime_type)
    end
  end

  it "uses the filename only to identify SVG" do
    MimeGuess.from_io?(IO::Memory.new("<svg/>")).should be_nil
    MimeGuess.guess(
      "document",
      io: IO::Memory.new("<svg/>"),
    ).should eq({".bin", "application/octet-stream"})
    MimeGuess.guess("icon.svg").should eq({".svg", "image/svg+xml"})
  end

  it "rejects truncated, malformed and unsupported ftyp box sizes" do
    headers = {
      "\x00\x00\x00\x10ftypavif",
      "\x00\x00\x00\x00ftypavif\x00\x00\x00\x00",
      "\x00\x00\x00\x0cftypavif\x00\x00\x00\x00",
      "\x00\x00\x00\x11ftypavif\x00\x00\x00\x00x",
      "\x00\x00\x00\x18ftypmif1\x00\x00\x00\x00avif",
      "\xff\xff\xff\xffftypavif\x00\x00\x00\x00",
      "\x00\x00\x00\x01ftyp\x00\x00\x00\x00\x00\x00\x00\x18avif\x00\x00\x00\x00",
      "\x00\x00\x10\x04ftypmif1\x00\x00\x00\x00" + "xxxx" * 1020 + "avif",
    }

    headers.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end

  it "rejects empty, short, unrelated and misleading headers" do
    headers = {
      "",
      "\xff\xd8\xff",
      "\x89PNG\r\n\x1a\n",
      "GIF89a",
      "BM",
      "II\x2a\x00",
      "\x00\x00\x00\x10ftypavi",
      "not an image: WEBP avif",
      "\x00\x00\x00\x10xxxxavif",
      "\x00\x00\x00\x14ftypheic\x00\x00\x00\x00mif1",
      "\x00\x00\x00\x10ftypmif1avif",
      "\x00\x00\x00\x10ftypmif1\x00\x00\x00\x00avif",
      "\x00\x00\x00\x18ftypmif1\x00\x00\x00\x00xavifxxx",
    }

    headers.each do |header|
      MimeGuess.from_io?(IO::Memory.new(header)).should be_nil
    end
  end
end
